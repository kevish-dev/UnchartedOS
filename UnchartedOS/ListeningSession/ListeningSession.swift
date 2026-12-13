import AppKit
import AVFAudio
import CoreGraphics
import Combine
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

nonisolated struct NearbyListeningMac: Identifiable, Equatable {
    let endpoint: NWEndpoint
    let name: String
    var id: NWEndpoint { endpoint }

    init?(endpoint: NWEndpoint) {
        guard case .service(let name, _, _, _) = endpoint else { return nil }
        self.endpoint = endpoint
        self.name = name
    }
}

@MainActor
final class ListeningSession: ObservableObject {
    enum Mode { case idle, hosting, joining }
    enum AudioPhase { case syncing, waiting, streaming }
    enum Discovery { case searching, ready, unavailable(String) }
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var status: String?
    @Published private(set) var pairingCode: String?
    @Published private(set) var nearbyMacs: [NearbyListeningMac] = []
    @Published private(set) var discovery: Discovery = .searching
    @Published private(set) var audioPhase: AudioPhase?
    @Published private(set) var guestHostName: String?
    @Published private(set) var hostIsDiscoverable = false

    var nowPlaying: PlaybackManager { player }
    @Published var guestDelayMilliseconds = UserDefaults.standard.integer(forKey: "listeningGuestDelay") {
        didSet { UserDefaults.standard.set(guestDelayMilliseconds, forKey: "listeningGuestDelay") }
    }

    private var guestDelay: Double { Double(min(150, max(-150, guestDelayMilliseconds))) / 1_000 }

    private let player: PlaybackManager
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var discoveryObservers: Set<UUID> = []
    private var advertisements: Set<NWEndpoint> = []
    private var firstAudioTask: Task<Void, Never>?
    private var credentials: ListeningPairing.HostCredentials?
    private var failedAttempts = 0
    private var lastAttempt: Double?
    private var paired = false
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

    func startDiscovery(for observer: UUID) {
        discoveryObservers.insert(observer)
        if browser == nil { refreshDiscovery() }
    }

    func stopDiscovery(for observer: UUID) {
        discoveryObservers.remove(observer)
        guard discoveryObservers.isEmpty else { return }
        browser?.cancel()
        browser = nil
        nearbyMacs = []
        discovery = .searching
    }

    func refreshDiscovery() {
        browser?.cancel()
        nearbyMacs = []
        discovery = .searching
        let browser = NWBrowser(for: .bonjour(type: ListeningPairing.serviceType, domain: nil),
                                using: Self.parameters())
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor [weak self, weak browser] in
                guard let self, let browser, self.browser === browser else { return }
                self.nearbyMacs = Set(results.map(\.endpoint)).compactMap(NearbyListeningMac.init)
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor [weak self, weak browser] in
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready:
                    self.discovery = .ready
                case .waiting(let error), .failed(let error):
                    self.nearbyMacs = []
                    self.discovery = .unavailable(Self.networkMessage(error))
                default:
                    break
                }
            }
        }
        browser.start(queue: .main)
    }

    func host(advertisedName: String = Host.current().localizedName ?? "Mac") {
        guard mode == .idle else { return }
        do {
            let listener = try NWListener(using: Self.parameters())
            listener.service = NWListener.Service(name: advertisedName,
                                                  type: ListeningPairing.serviceType)
            self.listener = listener
            mode = .hosting
            status = "Starting local session…"
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        if self.credentials == nil { self.rotateCode() }
                        self.status = self.hostIsDiscoverable ? "Waiting for another Mac." : "Looking for a local network…"
                    case .waiting(let error):
                        self.status = Self.networkMessage(error)
                    case .failed(let error):
                        self.end(Self.networkMessage(error))
                    default: break
                    }
                }
            }
            listener.serviceRegistrationUpdateHandler = { [weak self, weak listener] change in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener else { return }
                    switch change {
                    case .add(let endpoint): self.advertisements.insert(endpoint)
                    case .remove(let endpoint): self.advertisements.remove(endpoint)
                    @unknown default: return
                    }
                    let isDiscoverable = !self.advertisements.isEmpty
                    guard self.hostIsDiscoverable != isDiscoverable else { return }
                    self.hostIsDiscoverable = isDiscoverable
                    if self.link == nil {
                        self.status = isDiscoverable ? "Waiting for another Mac." : "Host is no longer visible. Checking the network…"
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener, self.link == nil,
                          let credentials = self.credentials else {
                        connection.cancel()
                        return
                    }
                    let now = ListeningClock.now
                    guard now - (self.lastAttempt ?? -.infinity) >= 1 else {
                        connection.cancel()
                        return
                    }
                    self.lastAttempt = now
                    self.connect(connection, role: .host(credentials))
                }
            }
            listener.start(queue: .main)
        } catch {
            end(error.localizedDescription)
        }
    }

    func join(_ mac: NearbyListeningMac, code: String) {
        guard mode == .idle, code.utf8.count == 6, ListeningPairing.digits(in: code) == code else { return }
        if player.isPlaying {
            status = "Pause local audio on this Mac, then join again."
            return
        }
        guestHostName = mac.name
        mode = .joining
        status = "Connecting to \(mac.name)…"
        connect(NWConnection(to: mac.endpoint, using: Self.parameters()), role: .guest(code))
    }

    func leave() { end("Listening session ended.") }

    func clearStatus() {
        if mode == .idle { status = nil }
    }

    private func rotateCode() {
        let credentials = ListeningPairing.HostCredentials()
        self.credentials = credentials
        pairingCode = credentials.code
        failedAttempts = 0
    }

    private func connect(_ network: NWConnection, role: ListeningConnection.Role) {
        let link = ListeningConnection(network, role: role)
        self.link = link
        lastReceived = ListeningClock.now
        link.onClose = { [weak self] reason in self?.connectionFailed(reason) }
        link.onMessage = { [weak self] kind, data in self?.receive(kind, data) }
        link.onReady = { [weak self] in
            guard let self else { return }
            self.paired = true
            self.lastReceived = ListeningClock.now
            self.audioPhase = .syncing
            self.status = "Synchronizing the speakers…"
            if self.mode == .hosting {
                self.stopAdvertising()
                self.pairingCode = nil
                self.credentials = nil
            } else {
                self.sendPing()
            }
        }
        link.start()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                self?.tick()
            }
        }
    }

    private func connectionFailed(_ reason: String) {
        guard mode == .hosting, !paired else {
            end(reason)
            return
        }
        timer?.cancel()
        timer = nil
        link?.close()
        link = nil
        lastReceived = nil
        failedAttempts += 1
        if failedAttempts >= 3 {
            rotateCode()
            status = "The pairing code changed. Use the new code to join."
        } else {
            status = "The other Mac couldn’t pair. It can try again with this code."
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
            let pcm = Data(data.dropFirst(8))
            let audibleAt = time - offset + guestDelay
            if output?.write(pcm, audibleAt: audibleAt) == true,
               audioPhase == .waiting, firstAudioTask == nil, Self.hasSignal(pcm) {
                firstAudioTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(max(0, audibleAt - ListeningClock.now))) }
                    catch { return }
                    self?.audioPhase = .streaming
                    self?.status = "Listening to the host’s audio."
                    self?.firstAudioTask = nil
                }
            }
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
            audioPhase = .waiting
            status = "Connected. Start playing audio on this Mac."
            publishTrack()
        } catch {
            end(error.localizedDescription)
        }
    }

    private func startGuestAudio() {
        do {
            let output = try startOutput()
            activated = true
            audioPhase = .waiting
            player.beginListeningGuest { [weak self] command in
                guard let data = try? JSONEncoder().encode(command) else { return }
                self?.link?.send(.command, data)
            }
            link?.send(.ready, ListeningMessage.timeData(output.presentationLatency))
            status = "Connected. Waiting for the host to play audio…"
        } catch {
            end(error.localizedDescription)
        }
    }

    private func broadcastAudio(_ data: Data, capturedAt time: Double) {
        guard activated, mode == .hosting else { return }
        let now = ListeningClock.now
        let playAt = (abs(time - now) < 1 ? time : now) + leadTime
        if Self.hasSignal(data) {
            if audioPhase != .streaming {
                audioPhase = .streaming
                status = "Sharing this Mac’s audio."
            }
            lastCapture = now
        }

        output?.write(data, audibleAt: playAt)
        var packet = ListeningMessage.timeData(playAt)
        packet.append(data)
        link?.send(.audio, packet)
    }

    private static func hasSignal(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 16 * MemoryLayout<Float>.size).contains {
                abs(bytes.loadUnaligned(fromByteOffset: $0, as: Float.self)) > 0.00001
            }
        }
    }

    private func sendPing() {
        link?.send(.ping, ListeningMessage.timeData(ListeningClock.now))
    }

    private func tick() {
        guard let lastReceived else { return }
        let now = ListeningClock.now
        if now - lastReceived > 12 {
            connectionFailed(paired
                ? "The other Mac stopped responding. Check that both Macs are on the same network."
                : "Pairing timed out. Check Local Network access on both Macs and allow UnchartedOS through the host’s firewall.")
            return
        }
        switch mode {
        case .joining where paired:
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
        let outputID = ObjectIdentifier(output)
        outputObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: output.configurationObject, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let output = self.output, ObjectIdentifier(output) == outputID else { return }
                self.end("The Mac’s audio output changed. Start a new listening session.")
            }
        }
        return output
    }

    private func stopAdvertising() {
        listener?.service = nil
        listener?.cancel()
        listener = nil
        advertisements.removeAll()
        hostIsDiscoverable = false
    }

    private func end(_ reason: String) {
        timer?.cancel()
        timer = nil
        firstAudioTask?.cancel()
        firstAudioTask = nil
        stopAdvertising()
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
        audioPhase = nil
        guestHostName = nil
        lastReceived = nil
        lastCapture = nil
        captureDeadline = nil
        lastArtwork = nil
        leadTime = ListeningPCM.leadTime
        clock = ListeningClockSync()
        pairingCode = nil
        credentials = nil
        failedAttempts = 0
        lastAttempt = nil
        paired = false
        mode = .idle
        status = reason
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    private static func networkMessage(_ error: NWError) -> String {
        // Bonjour reports kDNSServiceErr_PolicyDenied when local network access is blocked.
        if case .dns(-65570) = error {
            return "Allow UnchartedOS in System Settings → Privacy & Security → Local Network."
        }
        return error.localizedDescription
    }
}
