import AppKit
import AVFAudio
import CoreGraphics
import Combine
import CryptoKit
import Darwin
import Foundation
import MediaRemoteAdapter
import Network

nonisolated struct ListeningTrack: Codable {
    let title: String?
    let artist: String?
    let album: String?
    let duration: Double
    let position: Double
    let isPlaying: Bool
    let hostTime: Double
    let artwork: Data?
    var applicationName: String? = nil
    var bundleIdentifier: String? = nil
    var playbackRate: Double? = nil
}

nonisolated enum ListeningCommand: Codable {
    case playPause, previous, next
    case seek(Double)
}

@MainActor
final class ListeningSession: ObservableObject {
    enum Mode { case idle, hosting, joining }
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var status = "Share playback with another Mac on this network."
    @Published private(set) var invitation: String?
    @Published private(set) var guestIsPlaying = false
    @Published var guestDelayMilliseconds = UserDefaults.standard.integer(forKey: "listeningGuestDelay") {
        didSet { UserDefaults.standard.set(guestDelayMilliseconds, forKey: "listeningGuestDelay") }
    }

    private var guestDelay: Double { Double(min(150, max(-150, guestDelayMilliseconds))) / 1_000 }

    private let player: PlaybackManager
    private var listener: NWListener?
    private var link: ListeningConnection?
    private var output: ListeningOutput?
    private var tap: SystemAudioTap?
    private var outputObserver: NSObjectProtocol?
    private var leadTime = ListeningPCM.leadTime
    private var timer: Task<Void, Never>?
    private var lastReceived: Double?
    private var lastCapture: Double?
    private var captureDeadline: Double?
    private var clock = ListeningClockSync()
    private var lastArtwork: NSImage?
    private var activated = false
    private var captureID: UUID?

    init(player: PlaybackManager) { self.player = player }

    func host() {
        guard mode == .idle else { return }
        do {
            guard let address = Self.localIPv4() else { throw ListeningAudioError.noNetwork }
            let key = SymmetricKey(size: .bits256)
            let listener = try NWListener(using: Self.parameters())
            self.listener = listener
            mode = .hosting
            status = "Starting local session…"
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        guard let port = listener.port else { return }
                        self.invitation = ListeningInvite(address: address, port: port, key: key).text
                        self.status = "Waiting for the other Mac to join."
                    case .failed(let error): self.end(error.localizedDescription)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener, self.link == nil else {
                        connection.cancel()
                        return
                    }
                    self.connect(connection, key: key, isHost: true)
                }
            }
            listener.start(queue: .main)
        } catch {
            end(error.localizedDescription)
        }
    }

    func join(_ text: String) {
        guard mode == .idle else { return }
        guard let invite = ListeningInvite(text) else {
            status = "Paste the full invitation copied from the host Mac."
            return
        }
        if player.isPlaying {
            status = "Pause local music on this Mac, then join again."
            return
        }
        mode = .joining
        status = "Connecting to the host Mac…"
        connect(NWConnection(host: NWEndpoint.Host(invite.address), port: invite.port,
                             using: Self.parameters()), key: invite.key, isHost: false)
    }

    func leave() { end("Listening session ended.") }

    private func connect(_ network: NWConnection, key: SymmetricKey, isHost: Bool) {
        let link = ListeningConnection(network, key: key, isHost: isHost)
        self.link = link
        lastReceived = ListeningClock.now
        link.onClose = { [weak self] reason in self?.end(reason) }
        link.onMessage = { [weak self] kind, data in self?.receive(kind, data) }
        link.onReady = { [weak self] in
            guard let self else { return }
            self.status = isHost ? "Authenticating the other Mac…" : "Synchronizing with the host…"
            if !isHost { self.sendPing() }
        }
        link.start()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                self?.tick()
            }
        }
    }

    private func receive(_ kind: ListeningMessage, _ data: Data) {
        let now = ListeningClock.now
        lastReceived = now
        switch (mode, kind) {
        case (.hosting, .ping):
            guard data.count == 8, ListeningMessage.readTime(data) != nil else { return }
            var reply = data
            reply.append(ListeningMessage.timeData(now))
            link?.send(.pong, reply)
        case (.hosting, .ready):
            guard !activated else { return }
            if data.isEmpty {
                startHostAudio(guestLatency: 0)
            } else if data.count == 8, let latency = ListeningMessage.readTime(data),
                      (0...1).contains(latency) {
                startHostAudio(guestLatency: latency)
            }
        case (.hosting, .command):
            guard activated, let command = try? JSONDecoder().decode(ListeningCommand.self, from: data) else { return }
            switch command {
            case .playPause: player.togglePlayPause()
            case .previous: player.previousTrack()
            case .next: player.nextTrack()
            case .seek(let position): if position.isFinite { player.seek(to: position) }
            }
        case (.joining, .pong):
            guard data.count == 16, let sent = ListeningMessage.readTime(data),
                  let host = ListeningMessage.readTime(data, at: 8) else { return }
            clock.record(sent: sent, host: host, received: now)
            if clock.offset != nil, !activated { startGuestAudio() }
        case (.joining, .audio):
            guard activated, let offset = clock.offset, let time = ListeningMessage.readTime(data) else { return }
            output?.write(Data(data.dropFirst(8)), audibleAt: time - offset + guestDelay)
        case (.joining, .track):
            guard activated, let offset = clock.offset,
                  let track = try? JSONDecoder().decode(ListeningTrack.self, from: data) else { return }
            player.applyListeningTrack(track, hostNow: now + offset - guestDelay)
        default:
            break
        }
    }

    private func startHostAudio(guestLatency: Double) {
        do {
            let output = try startOutput()
            leadTime = max(ListeningPCM.leadTime, max(output.presentationLatency, guestLatency) + 0.22)
            let slots = DispatchSemaphore(value: 12)
            let captureID = UUID()
            self.captureID = captureID
            let tap = try SystemAudioTap() { [weak self] time, data in
                guard slots.wait(timeout: .now()) == .success else { return }
                Task { @MainActor [weak self] in
                    defer { slots.signal() }
                    guard let self, self.captureID == captureID else { return }
                    self.broadcastAudio(data, capturedAt: time)
                }
            }
            self.tap = tap
            try tap.start()
            activated = true
            player.listeningOutputDelay = leadTime
            listener?.cancel()
            listener = nil
            invitation = nil
            status = "Connected. Waiting for audio from this Mac…"
            publishTrack()
        } catch {
            end(error.localizedDescription)
        }
    }

    private func startGuestAudio() {
        do {
            let output = try startOutput()
            activated = true
            guestIsPlaying = true
            player.beginListeningGuest { [weak self] command in
                guard let data = try? JSONEncoder().encode(command) else { return }
                self?.link?.send(.command, data)
            }
            link?.send(.ready, ListeningMessage.timeData(output.presentationLatency))
            status = "Connected to the host’s audio."
        } catch {
            end(error.localizedDescription)
        }
    }

    private func broadcastAudio(_ data: Data, capturedAt time: Double) {
        guard activated, mode == .hosting else { return }
        let now = ListeningClock.now
        let playAt = (abs(time - now) < 1 ? time : now) + leadTime
        let hasSignal = data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 16 * MemoryLayout<Float>.size).contains {
                abs(bytes.loadUnaligned(fromByteOffset: $0, as: Float.self)) > 0.00001
            }
        }
        if hasSignal {
            if lastCapture == nil { status = "Sharing this Mac’s audio." }
            lastCapture = now
        }

        output?.write(data, audibleAt: playAt)
        var packet = ListeningMessage.timeData(playAt)
        packet.append(data)
        link?.send(.audio, packet)
    }

    private func sendPing() {
        link?.send(.ping, ListeningMessage.timeData(ListeningClock.now))
    }

    private func tick() {
        guard let lastReceived else { return }
        let now = ListeningClock.now
        if now - lastReceived > 12 {
            end("The other Mac stopped responding. Check that both Macs are on the same network.")
            return
        }
        switch mode {
        case .joining:
            sendPing()
        case .hosting where activated:
            if player.isPlaying, lastCapture == nil {
                if captureDeadline == nil { captureDeadline = now + 15 }
                if let captureDeadline, now >= captureDeadline {
                    end("No audio reached the capture. Check UnchartedOS’s system audio recording permission and try again.")
                    return
                }
            } else {
                captureDeadline = nil
            }
            publishTrack()
        default:
            break
        }
    }

    private func publishTrack() {
        let track = player.track
        let image = player.coverArtwork
        let artwork = image !== lastArtwork ? image.flatMap(Self.encodeArtwork) : nil
        lastArtwork = image
        let snapshot = ListeningTrack(title: track?.title, artist: track?.artist, album: track?.album,
                                      duration: player.duration, position: player.position(), isPlaying: player.isPlaying,
                                      hostTime: ListeningClock.now, artwork: artwork,
                                      applicationName: track?.applicationName, bundleIdentifier: track?.bundleIdentifier,
                                      playbackRate: track?.playbackRate)
        if let data = try? JSONEncoder().encode(snapshot) { link?.send(.track, data) }
    }

    private static func encodeArtwork(_ image: NSImage) -> Data? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 640 / Double(max(source.width, source.height)))
        let width = max(1, Int(Double(source.width) * scale))
        let height = max(1, Int(Double(source.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.88])
    }

    private func startOutput() throws -> ListeningOutput {
        let output = try ListeningOutput()
        self.output = output
        outputObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: output.configurationObject, queue: .main
        ) { [weak self, weak output] _ in
            Task { @MainActor [weak self, weak output] in
                guard let self, let output, self.output === output else { return }
                self.end("The Mac’s audio output changed. Start a new listening session.")
            }
        }
        return output
    }

    private func end(_ reason: String) {
        timer?.cancel()
        timer = nil
        listener?.cancel()
        listener = nil
        link?.close()
        link = nil
        captureID = nil
        tap?.stop()
        tap = nil
        if let outputObserver { NotificationCenter.default.removeObserver(outputObserver) }
        outputObserver = nil
        output?.stop()
        output = nil
        if mode == .joining, activated { player.endListeningGuest() }
        player.listeningOutputDelay = 0
        activated = false
        guestIsPlaying = false
        lastReceived = nil
        lastCapture = nil
        captureDeadline = nil
        lastArtwork = nil
        leadTime = ListeningPCM.leadTime
        clock = ListeningClockSync()
        invitation = nil
        mode = .idle
        status = reason
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
    }

    private static func localIPv4() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(first) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == AF_INET,
                  (interface.ifa_flags & UInt32(IFF_UP)) != 0,
                  String(cString: interface.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}
