import AVFAudio
import CoreAudio
import Foundation
import Synchronization

nonisolated enum ListeningAudioError: LocalizedError {
    case outputUnavailable
    case unsupportedFormat
    case coreAudio(String, OSStatus)
    case noNetwork

    var errorDescription: String? {
        switch self {
        case .outputUnavailable: "UnchartedOS could not isolate its own speaker output. Try starting the session again."
        case .unsupportedFormat: "The system audio format could not be read."
        case .coreAudio(let operation, let status): "\(operation) failed (Core Audio \(status))."
        case .noNetwork: "Connect this Mac to Wi-Fi or Ethernet before hosting."
        }
    }

    static func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else { throw Self.coreAudio(operation, status) }
    }
}

nonisolated enum ListeningPCM {
    static let sampleRate = 48_000.0
    static let bytesPerFrame = MemoryLayout<Float>.size * 2
    static let streamingHeadroom = 0.35
    static let lateJoinOutputReserve = 0.15
    static let minimumLateJoinHeadroom = 0.15
    static let maximumFrames = 16_384
}

@MainActor
protocol ListeningAudioCapture {
    func start() throws
    func stop()
}

nonisolated final class SystemAudioTap: ListeningAudioCapture {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var started = false

    init(onAudio: @escaping @Sendable (Double, Data) -> Void) throws {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = ProcessInfo.processInfo.processIdentifier
        var ownProcess = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let result = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size),
                                                &pid, &size, &ownProcess)
        // Only start capture once the output engine has an audio process to exclude.
        guard result == noErr, ownProcess != kAudioObjectUnknown else { throw ListeningAudioError.outputUnavailable }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcess])
        description.name = "UnchartedOS System Audio"
        description.isPrivate = true
        // The host plays through its scheduled output while this tap is active.
        description.muteBehavior = .mutedWhenTapped
        do {
            try ListeningAudioError.check(AudioHardwareCreateProcessTap(description, &tap), "Creating the system audio tap")
            address.mSelector = kAudioTapPropertyFormat
            var asbd = AudioStreamBasicDescription()
            size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try ListeningAudioError.check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &asbd),
                                          "Reading the system audio format")
            guard let input = AVAudioFormat(streamDescription: &asbd),
                  let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ListeningPCM.sampleRate,
                                             channels: 2, interleaved: true),
                  let converter = AudioTapConverter(input: input, output: output, onAudio: onAudio) else {
                throw ListeningAudioError.unsupportedFormat
            }

            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "UnchartedOS system audio capture",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true]]
            ]
            try ListeningAudioError.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device),
                                          "Creating the system audio capture device")
            try ListeningAudioError.check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) {
                _, inputData, inputTime, _, _ in
                let timestamp = inputTime.pointee
                let time = timestamp.mFlags.contains(.hostTimeValid)
                    ? AVAudioTime.seconds(forHostTime: timestamp.mHostTime) : ListeningClock.now
                converter.enqueue(inputData, at: time)
            }, "Preparing audio capture")
            guard ioProc != nil else { throw ListeningAudioError.unsupportedFormat }
        } catch {
            stop()
            throw error
        }
    }

    func start() throws {
        guard let ioProc, !started else { return }
        try ListeningAudioError.check(AudioDeviceStart(device, ioProc), "Starting system audio capture")
        started = true
    }

    nonisolated func stop() {
        if let ioProc {
            if started { AudioDeviceStop(device, ioProc) }
            AudioDeviceDestroyIOProcID(device, ioProc)
            self.ioProc = nil
        }
        started = false
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }
}

// Copies the HAL-owned bytes before returning from its callback. Conversion runs
// on a separate serial queue with a bounded number of buffers in flight.
private nonisolated final class AudioTapConverter: @unchecked Sendable {
    // The HAL callback owns the copy until it hands it to the conversion queue.
    private struct CapturedBuffer: @unchecked Sendable {
        let value: AVAudioPCMBuffer
    }

    private let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter?
    private let onAudio: @Sendable (Double, Data) -> Void
    private let queue = DispatchQueue(label: "unchartedos.listening.capture")
    private static let bufferCount = 8
    private let slots = DispatchSemaphore(value: bufferCount)
    private let captureBuffers: [CapturedBuffer]
    private var nextSlot = 0

    init?(input: AVAudioFormat, output: AVAudioFormat, onAudio: @escaping @Sendable (Double, Data) -> Void) {
        guard input.streamDescription.pointee.mBytesPerFrame > 0, input.sampleRate > 0 else { return nil }
        let converter = input == output ? nil : AVAudioConverter(from: input, to: output)
        guard input == output || converter != nil else { return nil }
        var buffers: [CapturedBuffer] = []
        for _ in 0..<Self.bufferCount {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(ListeningPCM.maximumFrames)) else {
                return nil
            }
            buffers.append(CapturedBuffer(value: buffer))
        }
        self.input = input
        self.output = output
        self.converter = converter
        self.onAudio = onAudio
        captureBuffers = buffers
        converter?.primeMethod = .none
    }

    func enqueue(_ inputData: UnsafePointer<AudioBufferList>, at time: Double) {
        let inputBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard let first = inputBuffers.first else { return }
        let frames = first.mDataByteSize / input.streamDescription.pointee.mBytesPerFrame
        guard frames > 0, frames <= ListeningPCM.maximumFrames, slots.wait(timeout: .now()) == .success else { return }
        // The IOProc fills buffers in order and the serial converter returns them in order.
        let captured = captureBuffers[nextSlot]
        let copy = captured.value
        copy.frameLength = frames
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard destination.count == inputBuffers.count else {
            slots.signal()
            return
        }
        for (source, target) in zip(inputBuffers, destination) {
            guard let src = source.mData, let dst = target.mData, source.mDataByteSize == target.mDataByteSize else {
                slots.signal()
                return
            }
            memcpy(dst, src, Int(source.mDataByteSize))
        }
        nextSlot = (nextSlot + 1) % captureBuffers.count
        queue.async {
            defer { self.slots.signal() }
            self.convert(captured.value, at: time)
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer, at time: Double) {
        guard let converter else {
            deliver(buffer, at: time)
            return
        }
        let frames = (Double(buffer.frameLength) * output.sampleRate / input.sampleRate).rounded(.up) + 64
        guard frames <= Double(ListeningPCM.maximumFrames),
              let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(frames)) else { return }
        var supplied = false
        let status = converter.convert(to: result, error: nil) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        if status != .error { deliver(result, at: time) }
    }

    private func deliver(_ buffer: AVAudioPCMBuffer, at time: Double) {
        guard buffer.frameLength > 0, let bytes = buffer.audioBufferList.pointee.mBuffers.mData else { return }
        onAudio(time, Data(bytes: bytes, count: Int(buffer.frameLength) * ListeningPCM.bytesPerFrame))
    }
}

@MainActor
protocol ListeningAudioOutput: AnyObject {
    var configurationObject: AnyObject { get }
    var presentationLatency: Double { get }
    @discardableResult func write(_ data: Data, audibleAt time: Double) -> Bool
    func stop()
}

nonisolated final class ListeningOutput: ListeningAudioOutput {
    private let engine = AVAudioEngine()
    private let ring = ListeningAudioRing()
    let presentationLatency: Double

    var configurationObject: AnyObject { engine }

    init() throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: ListeningPCM.sampleRate,
                                         channels: 2) else { throw ListeningAudioError.unsupportedFormat }
        let ring = self.ring
        let node = AVAudioSourceNode(format: format) { _, timestamp, frames, output in
            ring.render(timestamp: timestamp.pointee, frames: Int(frames), output: output)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        let latency = max(node.outputPresentationLatency, engine.outputNode.presentationLatency)
        presentationLatency = latency.isFinite ? min(1, max(0, latency)) : 0
    }

    @discardableResult
    func write(_ data: Data, audibleAt time: Double) -> Bool {
        ring.write(data, at: time - presentationLatency)
    }
    func stop() { engine.stop() }
}

nonisolated final class ListeningAudioRing: @unchecked Sendable {
    private let writeLock = NSLock()
    private let capacity = Int(ListeningPCM.sampleRate * 2)
    // Publish the frame number and both samples together so the render thread
    // can read buffered audio even while a new packet is being written.
    private let frames: UnsafeMutablePointer<Atomic<UInt128>>
    private var schedule = ListeningAudioSchedule()

    init() {
        frames = .allocate(capacity: capacity)
        for index in 0..<capacity {
            frames.advanced(by: index).initialize(to: Atomic(.max))
        }
    }

    deinit {
        frames.deinitialize(count: capacity)
        frames.deallocate()
    }

    @discardableResult
    func write(_ data: Data, at time: Double) -> Bool {
        let frames = data.count / ListeningPCM.bytesPerFrame
        let delay = time - ListeningClock.now
        guard (1...ListeningPCM.maximumFrames).contains(frames), data.count % ListeningPCM.bytesPerFrame == 0,
              (-0.1...1.5).contains(delay) else { return false }
        let first = Int64((time * ListeningPCM.sampleRate).rounded())
        writeLock.lock()
        defer { writeLock.unlock() }
        let packet = schedule.place(frame: first, count: frames)
        data.withUnsafeBytes { bytes in
            for frame in 0..<packet.count {
                let samples: UInt64
                if packet.count == frames {
                    samples = bytes.loadUnaligned(fromByteOffset: frame * ListeningPCM.bytesPerFrame, as: UInt64.self)
                } else {
                    let source = Double(frame) * Double(frames - 1) / Double(max(1, packet.count - 1))
                    let lower = Int(source)
                    let upper = min(frames - 1, lower + 1)
                    let fraction = Float(source - Double(lower))
                    let before = lower * ListeningPCM.bytesPerFrame
                    let after = upper * ListeningPCM.bytesPerFrame
                    let channelSize = MemoryLayout<Float>.size
                    let l = bytes.loadUnaligned(fromByteOffset: before, as: Float.self)
                    let r = bytes.loadUnaligned(fromByteOffset: before + channelSize, as: Float.self)
                    let lNext = bytes.loadUnaligned(fromByteOffset: after, as: Float.self)
                    let rNext = bytes.loadUnaligned(fromByteOffset: after + channelSize, as: Float.self)
                    let left = l + (lNext - l) * fraction
                    let right = r + (rNext - r) * fraction
                    samples = UInt64(left.bitPattern) | (UInt64(right.bitPattern) << 32)
                }
                let stamp = packet.first + Int64(frame)
                let index = Int(stamp % Int64(capacity))
                let sample = (UInt128(UInt64(stamp)) << 64) | UInt128(samples)
                self.frames[index].store(sample, ordering: .relaxed)
            }
        }
        return true
    }

    func render(timestamp: AudioTimeStamp, frames: Int, output: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        for buffer in buffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard buffers.count == 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let r = buffers[1].mData?.assumingMemoryBound(to: Float.self),
              frames <= Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size,
              frames <= Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.size,
              timestamp.mFlags.contains(.hostTimeValid) else { return }
        let first = Int64((AVAudioTime.seconds(forHostTime: timestamp.mHostTime) * ListeningPCM.sampleRate).rounded())
        for frame in 0..<frames {
            let stamp = first + Int64(frame)
            let index = Int(stamp % Int64(capacity))
            let sample = self.frames[index].load(ordering: .relaxed)
            if UInt64(truncatingIfNeeded: sample >> 64) == UInt64(stamp) {
                l[frame] = Float(bitPattern: UInt32(truncatingIfNeeded: sample))
                r[frame] = Float(bitPattern: UInt32(truncatingIfNeeded: sample >> 32))
            }
        }
    }
}

// Keep consecutive packets contiguous. Small discrepancies from clock drift or
// sample-rate conversion are spread over a packet instead of leaving a gap.
nonisolated struct ListeningAudioSchedule {
    private var nextFrame: Int64?

    mutating func place(frame: Int64, count: Int) -> (first: Int64, count: Int) {
        let first: Int64
        let length: Int
        if let nextFrame, abs(frame - nextFrame) <= 384 {
            first = nextFrame
            let limit = max(1, count / 200)
            length = max(1, count + max(-limit, min(limit, Int(frame - nextFrame))))
        } else {
            first = frame
            length = count
        }
        nextFrame = first + Int64(length)
        return (first, length)
    }
}
