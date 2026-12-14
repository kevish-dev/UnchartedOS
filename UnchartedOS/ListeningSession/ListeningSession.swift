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
    var youtubeVideoID: String? = nil
}

nonisolated enum ListeningCommand: Codable {
    case playPause, previous, next
    case seek(Double)
}

nonisolated struct NearbyListeningMac: Identifiable, Equatable {
    let endpoint: NWEndpoint
    let name: String
    let hasLANRoute: Bool
    var id: NWEndpoint { endpoint }

    init?(endpoint: NWEndpoint, interfaces: [NWInterface] = []) {
        guard case .service(let name, _, _, let interface) = endpoint else { return nil }
        self.endpoint = endpoint
        self.name = name
        let paths = interfaces.isEmpty ? interface.map { [$0] } ?? [] : interfaces
        hasLANRoute = paths.contains { path in
            switch path.type {
            case .wiredEthernet, .loopback: true
            case .wifi: !path.name.hasPrefix("awdl") && !path.name.hasPrefix("llw")
            default: false
            }
        }
    }

    var playbackEndpoint: NWEndpoint {
        guard hasLANRoute, case .service(let name, let type, let domain, _) = endpoint else { return endpoint }
        return .service(name: name, type: type, domain: domain, interface: nil)
    }
}

@MainActor
final class ListeningSession: ObservableObject {
    enum Mode { case idle, hosting, joining }
    enum AudioPhase { case syncing, waiting, streaming }
    enum Discovery { case searching, ready, unavailable(String) }

    private struct HostedGuest {
        enum Phase { case pairing, syncing, ready }

        let link: ListeningConnection
        var phase: Phase = .pairing
        var deadline: Double
    }

    static let maximumGuests = 8
    private static let peerTimeout = 12.0
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var status: String?
    @Published private(set) var pairingCode: String?
    @Published private(set) var nearbyMacs: [NearbyListeningMac] = []
    @Published private(set) var discovery: Discovery = .searching
    @Published private(set) var audioPhase: AudioPhase?
    @Published private(set) var guestHostName: String?
    @Published private(set) var hostIsDiscoverable = false
    @Published private(set) var guestCount = 0

    var hostingPort: NWEndpoint.Port? { listener?.port }

    var nowPlaying: PlaybackManager { player }
    @Published var guestDelayMilliseconds = UserDefaults.standard.integer(forKey: "listeningGuestDelay") {
        didSet { UserDefaults.standard.set(guestDelayMilliseconds, forKey: "listeningGuestDelay") }
    }

    private var guestDelay: Double { Double(min(150, max(-150, guestDelayMilliseconds))) / 1_000 }

    private let player: PlaybackManager
    private let makeOutput: () throws -> any ListeningAudioOutput
    private let makeCapture: (@escaping @Sendable (Double, Data) -> Void) throws -> any ListeningAudioCapture
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var discoveryObservers: Set<UUID> = []
    private var advertisements: Set<NWEndpoint> = []
    private var firstAudioTask: Task<Void, Never>?
    private var credentials: ListeningPairing.HostCredentials?
    private var failedAttempts = 0
    private var guests: [UUID: HostedGuest] = [:]
    private var paired = false
    private var link: ListeningConnection?
    private var output: (any ListeningAudioOutput)?
    private var tap: (any ListeningAudioCapture)?
    private var outputObserver: NSObjectProtocol?
    private var leadTime: Double = 0
    private var timer: Task<Void, Never>?
    private var lastReceived: Double?
    private var lastCapture: Double?
    private var captureDeadline: Double?
    private var clock = ListeningClockSync()
    private var lastArtwork: NSImage?
    private var encodedArtwork: Data?
    private var activated = false
    private var captureID: UUID?

    init(player: PlaybackManager,
         makeOutput: @escaping () throws -> any ListeningAudioOutput = { try ListeningOutput() },
         makeCapture: @escaping (@escaping @Sendable (Double, Data) -> Void) throws -> any ListeningAudioCapture = {
             try SystemAudioTap(onAudio: $0)
         }) {
        self.player = player
        self.makeOutput = makeOutput
        self.makeCapture = makeCapture
    }

    func startDiscovery(for observer: UUID) {
        discoveryObservers.insert(observer)
        if browser == nil { refreshDiscovery() }
    }

    func stopDiscovery(for observer: UUID) {
        discoveryObservers.remove(observer)
        if discoveryObservers.isEmpty { stopBrowsing() }
    }

    private func stopBrowsing() {
        browser?.cancel()
        browser = nil
        nearbyMacs = []
        discovery = .searching
    }

    func refreshDiscovery() {
        guard mode == .idle else { return }
        stopBrowsing()
        let browser = NWBrowser(for: .bonjour(type: ListeningPairing.serviceType, domain: nil),
                                using: Self.parameters())
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor [weak self, weak browser] in
                guard let self, let browser, self.browser === browser else { return }
                self.nearbyMacs = results.compactMap { NearbyListeningMac(endpoint: $0.endpoint, interfaces: $0.interfaces) }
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
            stopBrowsing()
            status = "Starting local session…"
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        if self.credentials == nil { self.rotateCode() }
                        if !self.activated {
                            self.status = self.hostIsDiscoverable ? "Waiting for guest Macs." : "Looking for a local network…"
                        }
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
                    if !isDiscoverable {
                        self.status = "Host is no longer visible. Checking the network…"
                    } else if !self.activated {
                        self.status = "Waiting for guest Macs."
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener, let credentials = self.credentials,
                          self.guests.count < Self.maximumGuests else {
                        connection.cancel()
                        return
                    }
                    self.acceptGuest(connection, credentials: credentials)
                }
            }
            listener.start(queue: .main)
            startTimer()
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
        stopBrowsing()
        status = "Connecting to \(mac.name)…"
        // Use normal LAN routing whenever the same host is reachable there.
        let parameters = Self.parameters(includePeerToPeer: !mac.hasLANRoute)
        connectToHost(NWConnection(to: mac.playbackEndpoint, using: parameters), code: code)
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

    private func acceptGuest(_ network: NWConnection, credentials: ListeningPairing.HostCredentials) {
        let id = UUID()
        let connection = ListeningConnection(network, role: .host(credentials))
        guests[id] = HostedGuest(link: connection, deadline: ListeningClock.now + Self.peerTimeout)
        connection.onReady = { [weak self] in
            guard let self, self.guests[id] != nil else { return }
            self.guests[id]?.phase = .syncing
            self.guests[id]?.deadline = ListeningClock.now + Self.peerTimeout
        }
        connection.onMessage = { [weak self] kind, body in self?.receiveFromGuest(id, kind, body) }
        connection.onClose = { [weak self] _ in self?.removeGuest(id) }
        connection.start()
    }

    private func removeGuest(_ id: UUID) {
        guard let guest = guests.removeValue(forKey: id) else { return }
        guest.link.close()
        switch guest.phase {
        case .pairing:
            failedAttempts += 1
            if failedAttempts >= 3 {
                rotateCode()
                for (pendingID, pending) in guests.filter({ $0.value.phase == .pairing }) {
                    pending.link.close()
                    guests.removeValue(forKey: pendingID)
                }
                status = "The pairing code changed. New guests can use the updated code."
            }
        case .syncing:
            break
        case .ready:
            guestCount -= 1
            if guestCount == 0 {
                stopPlayback()
                status = hostIsDiscoverable ? "Waiting for guest Macs." : "Looking for a local network…"
            }
        }
    }

    private func connectToHost(_ network: NWConnection, code: String) {
        let connection = ListeningConnection(network, role: .guest(code))
        link = connection
        lastReceived = ListeningClock.now
        connection.onClose = { [weak self] reason in self?.end(reason) }
        connection.onMessage = { [weak self] kind, body in self?.receiveFromHost(kind, body) }
        connection.onReady = { [weak self] in
            guard let self else { return }
            self.paired = true
            self.lastReceived = ListeningClock.now
            self.audioPhase = .syncing
            self.status = "Synchronizing the speakers…"
            self.sendPing()
        }
        connection.start()
        startTimer()
    }

    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                self?.tick()
            }
        }
    }

    private func receiveFromGuest(_ id: UUID, _ kind: ListeningMessage, _ data: Data) {
        guard let guest = guests[id], guest.phase != .pairing else { return }
        if guest.phase == .ready { guests[id]?.deadline = ListeningClock.now + Self.peerTimeout }
        switch kind {
        case .ping:
            guard data.count == 8, ListeningMessage.readTime(data) != nil else { return }
            var reply = data
            reply.append(ListeningMessage.timeData(ListeningClock.now))
            guest.link.send(.pong, reply)
        case .ready:
            guard guest.phase == .syncing else { return }
            let latency = data.isEmpty ? 0 : (data.count == 8 ? ListeningMessage.readTime(data) : nil)
            guard let latency, (0...1).contains(latency) else { return }
            if activated, latency > leadTime - ListeningPCM.minimumLateJoinHeadroom {
                let reason = "This Mac’s audio output is too slow for the current session. Switch to another output or ask the host to restart and join first."
                guest.link.send(.unavailable, Data(reason.utf8)) { [weak self] in self?.removeGuest(id) }
                return
            }
            if !activated { startHostAudio(guestLatency: latency) }
            guard activated, guests[id] != nil else { return }
            guests[id]?.phase = .ready
            guests[id]?.deadline = ListeningClock.now + Self.peerTimeout
            guestCount += 1
            if player.coverArtwork !== lastArtwork {
                publishTrack(to: readyGuestLinks)
            } else {
                publishTrack(to: [guest.link], needsArtwork: true)
            }
        case .command:
            guard guest.phase == .ready, activated,
                  let command = try? JSONDecoder().decode(ListeningCommand.self, from: data) else { return }
            switch command {
            case .playPause: player.togglePlayPause()
            case .previous: player.previousTrack()
            case .next: player.nextTrack()
            case .seek(let position): if position.isFinite { player.seek(to: position) }
            }
        default:
            break
        }
    }

    private func receiveFromHost(_ kind: ListeningMessage, _ data: Data) {
        let now = ListeningClock.now
        lastReceived = now
        switch kind {
        case .unavailable:
            let reason = data.count < 512 ? String(data: data, encoding: .utf8) : nil
            end(reason ?? "The host could not add this Mac.")
        case .pong:
            guard data.count == 16, let sent = ListeningMessage.readTime(data),
                  let host = ListeningMessage.readTime(data, at: 8) else { return }
            clock.record(sent: sent, host: host, received: now)
            if clock.offset != nil, !activated { startGuestAudio() }
        case .audio:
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
        case .track:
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
            // Keep a fixed audible deadline while guests join and leave.
            leadTime = max(output.presentationLatency, guestLatency, ListeningPCM.lateJoinOutputReserve)
                + ListeningPCM.streamingHeadroom
            let slots = DispatchSemaphore(value: 12)
            let captureID = UUID()
            self.captureID = captureID
            let tap = try makeCapture { [weak self] time, data in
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
        for peer in readyGuestLinks { peer.send(.audio, packet) }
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

    private var readyGuestLinks: [ListeningConnection] {
        guests.values.compactMap { $0.phase == .ready ? $0.link : nil }
    }

    private func tick() {
        let now = ListeningClock.now
        switch mode {
        case .joining:
            if let lastReceived, now - lastReceived > Self.peerTimeout {
                end(paired
                    ? "The other Mac stopped responding. Check that both Macs are on the same network."
                    : "Pairing timed out. Check Local Network access on both Macs and allow UnchartedOS through the host’s firewall.")
            } else if paired {
                sendPing()
            }
        case .hosting:
            for id in guests.compactMap({ $0.value.deadline < now ? $0.key : nil }) {
                removeGuest(id)
            }
            guard activated else { return }
            if player.isPlaying, lastCapture == nil {
                if captureDeadline == nil { captureDeadline = now + 15 }
                if let captureDeadline, now >= captureDeadline {
                    end("No audio reached the capture. Check UnchartedOS’s system audio recording permission and try again.")
                    return
                }
            } else {
                captureDeadline = nil
            }
            publishTrack(to: readyGuestLinks)
        case .idle:
            break
        }
    }

    private func publishTrack(to peers: [ListeningConnection], needsArtwork: Bool = false) {
        guard !peers.isEmpty else { return }
        let image = player.coverArtwork
        let artworkChanged = image !== lastArtwork
        if artworkChanged {
            encodedArtwork = image.flatMap(Self.encodeArtwork)
            lastArtwork = image
        }
        let track = player.track
        let snapshot = ListeningTrack(title: track?.title, artist: track?.artist, album: track?.album,
                                      duration: player.duration, position: player.position(), isPlaying: player.isPlaying,
                                      hostTime: ListeningClock.now, artwork: artworkChanged || needsArtwork ? encodedArtwork : nil,
                                      applicationName: track?.applicationName, bundleIdentifier: track?.bundleIdentifier,
                                      playbackRate: track?.playbackRate, youtubeVideoID: player.youtubeVideoID)
        if let data = try? JSONEncoder().encode(snapshot) {
            for peer in peers { peer.send(.track, data) }
        }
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

    private func startOutput() throws -> any ListeningAudioOutput {
        let output = try makeOutput()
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

    private func stopAudioOutput() {
        if let outputObserver { NotificationCenter.default.removeObserver(outputObserver) }
        outputObserver = nil
        output?.stop()
        output = nil
    }

    private func stopPlayback() {
        captureID = nil
        tap?.stop()
        tap = nil
        stopAudioOutput()
        player.listeningOutputDelay = 0
        activated = false
        audioPhase = nil
        lastCapture = nil
        captureDeadline = nil
        lastArtwork = nil
        encodedArtwork = nil
        leadTime = 0
    }

    private func end(_ reason: String) {
        timer?.cancel()
        timer = nil
        firstAudioTask?.cancel()
        firstAudioTask = nil
        stopAdvertising()
        link?.close()
        link = nil
        for guest in guests.values { guest.link.close() }
        guests.removeAll()
        guestCount = 0
        if mode == .joining, activated { player.endListeningGuest() }
        stopPlayback()
        guestHostName = nil
        lastReceived = nil
        clock = ListeningClockSync()
        pairingCode = nil
        credentials = nil
        failedAttempts = 0
        paired = false
        mode = .idle
        status = reason
        if !discoveryObservers.isEmpty { refreshDiscovery() }
    }

    private static func parameters(includePeerToPeer: Bool = true) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = includePeerToPeer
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
