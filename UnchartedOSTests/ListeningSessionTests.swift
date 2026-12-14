import AVFAudio
import CoreAudio
import Foundation
import MediaRemoteAdapter
import Network
import XCTest
@testable import UnchartedOS

final class ListeningSessionTests: XCTestCase {
    func testClockUsesTheFastestSampleAndLimitsLaterCorrections() {
        var clock = ListeningClockSync()
        clock.record(sent: 10, host: 52, received: 10.8)
        clock.record(sent: 11, host: 52.01, received: 11.02)
        XCTAssertNil(clock.offset)
        clock.record(sent: 12, host: 53.1, received: 12.4)
        XCTAssertEqual(clock.offset ?? 0, 41, accuracy: 0.00001)
        clock.record(sent: 13, host: 54.5, received: 13.01)
        XCTAssertEqual(clock.offset ?? 0, 41.00025, accuracy: 0.00001)
    }

    func testClockRejectsAnAsymmetricProbeAmongFastSamples() {
        var clock = ListeningClockSync()
        clock.record(sent: 1, host: 51.005, received: 1.01)
        clock.record(sent: 2, host: 52.009, received: 2.01)
        clock.record(sent: 3, host: 53.005, received: 3.01)
        XCTAssertEqual(clock.offset ?? 0, 50, accuracy: 0.00001)
    }

    func testAudioScheduleAbsorbsSmallTimingCorrectionsAndReanchorsOnGaps() {
        var schedule = ListeningAudioSchedule()
        let first = schedule.place(frame: 10_000, count: 480)
        let later = schedule.place(frame: 10_483, count: 480)
        let earlier = schedule.place(frame: 10_958, count: 480)
        let gap = schedule.place(frame: 12_000, count: 480)

        XCTAssertEqual(first.first, 10_000)
        XCTAssertEqual(later.first, first.first + Int64(first.count))
        XCTAssertEqual(later.count, 482)
        XCTAssertEqual(earlier.first, later.first + Int64(later.count))
        XCTAssertEqual(earlier.count, 478)
        XCTAssertEqual(gap.first, 12_000)
        XCTAssertEqual(gap.count, 480)
    }

    func testPairingCodePreservesLeadingZerosAndAcceptsPastedSpaces() {
        XCTAssertEqual(ListeningPairing.digits(in: "  001 234  "), "001234")
        XCTAssertEqual(ListeningPairing.digits(in: "AB-1234567"), "123456")
        XCTAssertEqual(ListeningPairing.digits(in: "۱۲۳۴۵۶"), "")
        let credentials = ListeningPairing.HostCredentials()
        XCTAssertEqual(credentials.code.utf8.count, 6)
        XCTAssertEqual(ListeningPairing.digits(in: credentials.code), credentials.code)
        XCTAssertEqual(credentials.salt.count, ListeningPairing.saltSize)
        XCTAssertNil(NearbyListeningMac(endpoint: .hostPort(host: "127.0.0.1", port: 4812)))
        let host = NearbyListeningMac(endpoint: .service(name: "Studio Mac", type: ListeningPairing.serviceType,
                                                          domain: "local.", interface: nil))
        XCTAssertEqual(host?.name, "Studio Mac")
        XCTAssertNil(ListeningMessage.readTime(ListeningMessage.timeData(.infinity)))
    }

    func testStereoAudioRendersOnlyAtItsScheduledTime() throws {
        let ring = ListeningAudioRing()
        let rate = ListeningPCM.sampleRate
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        output.frameLength = 4
        let channels = try XCTUnwrap(output.floatChannelData)
        var time = AudioTimeStamp()
        time.mFlags = .hostTimeValid
        let start = ((ListeningClock.now + 0.25) * rate).rounded() / rate
        let samples: [Float] = [0.25, 0.5, 0.1, -0.2]
        ring.write(samples.withUnsafeBytes { Data($0) }, at: start)

        time.mHostTime = AVAudioTime.hostTime(forSeconds: start - 1 / rate)
        ring.render(timestamp: time, frames: 4, output: output.mutableAudioBufferList)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: channels[0], count: 4)), [0, 0.25, 0.1, 0])
        XCTAssertEqual(Array(UnsafeBufferPointer(start: channels[1], count: 4)), [0, 0.5, -0.2, 0])
    }

    func testBufferedAudioKeepsRenderingDuringIncomingPacketBursts() throws {
        let ring = ListeningAudioRing()
        let sampleRate = ListeningPCM.sampleRate
        let frameCount = 512
        let interleaved = Array(repeating: [Float(0.25), Float(-0.5)], count: frameCount).flatMap { $0 }
        let buffered = interleaved.withUnsafeBytes { Data($0) }
        let nextPacket = Data(repeating: 0, count: ListeningPCM.maximumFrames * ListeningPCM.bytesPerFrame)
        let renderTime = ((ListeningClock.now + 0.3) * sampleRate).rounded() / sampleRate
        XCTAssertTrue(ring.write(buffered, at: renderTime))

        let writerStarted = DispatchSemaphore(value: 0)
        let writerFinished = expectation(description: "Burst packets written")
        DispatchQueue.global(qos: .userInitiated).async {
            writerStarted.signal()
            for _ in 0..<128 {
                ring.write(nextPacket, at: renderTime + 0.3)
            }
            writerFinished.fulfill()
        }

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)))
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .hostTimeValid
        timestamp.mHostTime = AVAudioTime.hostTime(forSeconds: renderTime)

        XCTAssertEqual(writerStarted.wait(timeout: .now() + 2), .success)
        for _ in 0..<512 {
            ring.render(timestamp: timestamp, frames: frameCount, output: buffer.mutableAudioBufferList)
            let left = UnsafeBufferPointer(start: channels[0], count: frameCount)
            let right = UnsafeBufferPointer(start: channels[1], count: frameCount)
            guard left.allSatisfy({ $0 == 0.25 }), right.allSatisfy({ $0 == -0.5 }) else {
                XCTFail("Receiving the next packet dropped already buffered audio")
                break
            }
        }
        wait(for: [writerFinished], timeout: 5)
    }

    @MainActor
    func testGuestMirrorsTheHostAndRoutesControls() {
        let player = PlaybackManager()
        player.update(.init(title: "Local", isPlaying: false))
        var commands: [ListeningCommand] = []
        player.beginListeningGuest { commands.append($0) }
        player.applyListeningTrack(ListeningTrack(title: "Remote", artist: "Artist", album: "Album",
                                                  duration: 180, position: 30, isPlaying: true,
                                                  hostTime: 100, artwork: nil,
                                                  applicationName: "Google Chrome",
                                                  bundleIdentifier: "com.google.Chrome", playbackRate: 1.5), hostNow: 100.2)
        XCTAssertEqual(player.track?.title, "Remote")
        XCTAssertEqual(player.track?.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(player.track?.playbackRate, 1.5)
        XCTAssertEqual(player.position(), 30.3, accuracy: 0.05)
        player.update(.init(title: "New local", isPlaying: false))
        XCTAssertEqual(player.track?.title, "Remote")
        player.nextTrack()
        player.seek(to: 45)
        guard commands.count == 2 else { return XCTFail("Expected two commands") }
        guard case .next = commands[0], case .seek(45) = commands[1] else {
            return XCTFail("Remote controls should go to the host")
        }
        player.endListeningGuest()
        XCTAssertEqual(player.track?.title, "New local")
    }

    @MainActor
    func testBonjourFindsAndRemovesLiveHostAcrossListeningViews() async throws {
        let host = ListeningSession(player: PlaybackManager())
        let guest = ListeningSession(player: PlaybackManager())
        let menu = UUID()
        let settings = UUID()
        let hostName = "UnchartedOS Test " + UUID().uuidString.prefix(8)
        guest.startDiscovery(for: menu)
        guest.startDiscovery(for: settings)
        guest.stopDiscovery(for: settings)
        host.host(advertisedName: hostName)
        defer {
            host.leave()
            guest.stopDiscovery(for: menu)
        }

        try await waitForDiscovery("The guest did not find the live host") {
            host.hostIsDiscoverable && host.pairingCode != nil && guest.nearbyMacs.contains {
                $0.name == hostName
            }
        }
        host.leave()
        try await waitForDiscovery("The guest kept listing the stopped host") {
            !guest.nearbyMacs.contains { $0.name == hostName }
        }
    }

    @MainActor
    private func waitForDiscovery(_ message: String, _ condition: () -> Bool,
                                  file: StaticString = #filePath, line: UInt = #line) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while !condition() && clock.now < deadline {
            try await clock.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    @MainActor
    func testGroupSharesDeadlinesAndKeepsPlayingWhenGuestsLeave() async throws {
        let output = GroupOutput()
        var capture: GroupCapture?
        let player = PlaybackManager()
        player.update(.init(title: "Group track", isPlaying: true))
        let room = ListeningSession(player: player, makeOutput: { output }, makeCapture: { callback in
            let tap = GroupCapture(callback: callback)
            capture = tap
            return tap
        })
        room.host(advertisedName: "UnchartedOS Group Test " + UUID().uuidString.prefix(8))
        defer { room.leave() }
        try await waitForDiscovery("Host did not open the room") {
            room.hostingPort != nil && room.pairingCode != nil && room.hostIsDiscoverable
        }
        let port = try XCTUnwrap(room.hostingPort)
        let code = try XCTUnwrap(room.pairingCode)
        let first = GroupGuest(port: port, code: code, latency: 0.01)
        let second = GroupGuest(port: port, code: code, latency: 0.22)
        let slow = GroupGuest(port: port, code: code, latency: 0.8)
        defer {
            first.link.close()
            second.link.close()
            slow.link.close()
        }

        first.link.start()
        try await waitForDiscovery("First guest did not start playback") { room.guestCount == 1 }
        let originalCapture = try XCTUnwrap(capture)
        let originalLead = player.listeningOutputDelay
        originalCapture.emit()
        try await waitForDiscovery("First guest did not get audio") { first.audio.count == 1 }

        second.link.start()
        try await waitForDiscovery("Late guest did not receive the current track") {
            room.guestCount == 2 && second.track?.title == "Group track"
        }
        XCTAssertEqual(room.pairingCode, code)
        XCTAssertTrue(room.hostIsDiscoverable)
        XCTAssertTrue(capture === originalCapture)
        XCTAssertEqual(player.listeningOutputDelay, originalLead)
        originalCapture.emit()
        try await waitForDiscovery("Both guests did not receive audio") { first.audio.count == 2 && second.audio.count == 1 }
        XCTAssertEqual(first.audio.last, second.audio.last)
        XCTAssertEqual(second.audio.last.flatMap { ListeningMessage.readTime($0) }, output.audibleTimes.last)

        slow.link.start()
        try await waitForDiscovery("The slow guest was not told why it could not join") {
            slow.rejection?.contains("too slow") == true
        }
        XCTAssertEqual(room.guestCount, 2)
        XCTAssertTrue(slow.audio.isEmpty)
        XCTAssertEqual(player.listeningOutputDelay, originalLead)

        first.link.close()
        try await waitForDiscovery("Departing guest was not removed") { room.guestCount == 1 }
        originalCapture.emit()
        try await waitForDiscovery("The remaining guest stopped receiving audio") { second.audio.count == 2 }
        XCTAssertFalse(originalCapture.stopped)

        second.link.close()
        try await waitForDiscovery("Last guest did not restore local playback") {
            room.guestCount == 0 && originalCapture.stopped
        }
        XCTAssertEqual(room.mode, .hosting)
        XCTAssertTrue(room.hostIsDiscoverable)
        XCTAssertEqual(room.pairingCode, code)
        XCTAssertEqual(player.listeningOutputDelay, 0)
    }

    @MainActor
    private final class GroupGuest {
        let link: ListeningConnection
        var track: ListeningTrack?
        var audio: [Data] = []
        var rejection: String?

        init(port: NWEndpoint.Port, code: String, latency: Double) {
            link = ListeningConnection(NWConnection(host: "127.0.0.1", port: port, using: .tcp), role: .guest(code))
            link.onReady = { [weak link] in
                link?.send(.ready, ListeningMessage.timeData(latency))
            }
            link.onMessage = { [weak self] kind, bytes in
                if kind == .audio { self?.audio.append(bytes) }
                if kind == .track { self?.track = try? JSONDecoder().decode(ListeningTrack.self, from: bytes) }
                if kind == .unavailable { self?.rejection = String(data: bytes, encoding: .utf8) }
            }
        }
    }

    @MainActor
    private final class GroupOutput: ListeningAudioOutput {
        let presentationLatency = 0.01
        var configurationObject: AnyObject { self }
        var audibleTimes: [Double] = []

        func write(_ data: Data, audibleAt time: Double) -> Bool {
            audibleTimes.append(time)
            return true
        }

        func stop() {}
    }

    @MainActor
    private final class GroupCapture: ListeningAudioCapture {
        private let callback: @Sendable (Double, Data) -> Void
        private(set) var stopped = false

        init(callback: @escaping @Sendable (Double, Data) -> Void) { self.callback = callback }

        func start() throws {}
        func stop() { stopped = true }

        func emit() {
            let samples: [Float] = [0.25, -0.5]
            callback(ListeningClock.now, samples.withUnsafeBytes { Data($0) })
        }
    }

    @MainActor
    func testEncryptedFramesRoundTripAfterCorrectCode() async throws {
        try await checkPairing(guestCode: "001234", expectingSuccess: true)
    }

    @MainActor
    func testIncorrectCodeNeverEnablesPlayback() async throws {
        try await checkPairing(guestCode: "001235", expectingSuccess: false)
    }

    @MainActor
    private func checkPairing(guestCode: String, expectingSuccess: Bool) async throws {
        let credentials = ListeningPairing.HostCredentials(code: "001234")
        let listener = try NWListener(using: .tcp)
        let finished = expectation(description: expectingSuccess ? "The guest received encrypted audio"
                                                                    : "The guest was rejected")
        let sent = Data([1, 2, 3, 4])
        let reply = Data([5, 6, 7])
        var host: ListeningConnection?
        var guest: ListeningConnection?
        defer {
            host?.close()
            guest?.close()
            listener.cancel()
        }

        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let peer = ListeningConnection(connection, role: .host(credentials))
                host = peer
                peer.onReady = { XCTAssertTrue(expectingSuccess, "The host must reject a wrong code") }
                peer.onMessage = { [weak peer] kind, data in
                    XCTAssertTrue(expectingSuccess)
                    XCTAssertEqual(kind, .audio)
                    XCTAssertEqual(data, sent)
                    peer?.send(.pong, reply)
                }
                peer.start()
            }
        }
        listener.stateUpdateHandler = { [weak listener] state in
            guard case .ready = state, let port = listener?.port else { return }
            Task { @MainActor in
                let client = ListeningConnection(NWConnection(host: "127.0.0.1", port: port, using: .tcp),
                                                 role: .guest(guestCode))
                guest = client
                client.onReady = { [weak client] in
                    XCTAssertTrue(expectingSuccess, "The guest must reject a wrong code")
                    if expectingSuccess { client?.send(.audio, sent) }
                }
                client.onClose = { reason in
                    if !expectingSuccess {
                        XCTAssertTrue(reason.contains("code"), reason)
                        finished.fulfill()
                    }
                }
                client.onMessage = { kind, data in
                    XCTAssertEqual(kind, .pong)
                    XCTAssertEqual(data, reply)
                    if expectingSuccess { finished.fulfill() }
                }
                client.start()
            }
        }
        listener.start(queue: .main)
        await fulfillment(of: [finished], timeout: 8)
    }
}
