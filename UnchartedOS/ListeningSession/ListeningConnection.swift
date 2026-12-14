import AVFAudio
import CryptoKit
import Foundation
import Network
import SRP

nonisolated enum ListeningClock {
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
}

nonisolated struct ListeningClockSync {
    private var samples: [(roundTrip: Double, offset: Double)] = []
    private(set) var offset: Double?

    mutating func record(sent: Double, host: Double, received: Double) {
        let roundTrip = received - sent
        guard roundTrip.isFinite, host.isFinite, (0...1).contains(roundTrip) else { return }
        samples.append((roundTrip, host - (sent + roundTrip / 2)))
        if samples.count > 12 { samples.removeFirst() }
        guard samples.count >= 3, let fastest = samples.map(\.roundTrip).min() else { return }
        let offsets = samples.filter { $0.roundTrip <= fastest + 0.004 }.map(\.offset).sorted()
        let median = (offsets[(offsets.count - 1) / 2] + offsets[offsets.count / 2]) / 2
        // Fast probes reduce queueing bias. The median and a small adjustment
        // limit keep occasional asymmetric packets from moving playback abruptly.
        offset = offset.map { $0 + max(-0.00025, min(0.00025, (median - $0) * 0.2)) } ?? median
    }
}

nonisolated enum ListeningMessage: UInt8 {
    case ping = 1, pong, audio, track, command, ready, unavailable

    static func timeData(_ time: Double) -> Data {
        var bits = time.bitPattern.bigEndian
        return withUnsafeBytes(of: &bits) { Data($0) }
    }

    static func readTime(_ data: Data, at offset: Int = 0) -> Double? {
        guard offset >= 0, data.count >= offset + 8 else { return nil }
        let bits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
        let time = Double(bitPattern: UInt64(bigEndian: bits))
        return time.isFinite ? time : nil
    }
}

nonisolated enum ListeningPairing {
    static let serviceType = "_unchartedos._tcp"
    static let configuration = SRPConfiguration<SHA256>(.N2048)
    static let identity = "UnchartedOS Listen Together"
    static let magic = Data("UOSPAIR1".utf8)
    static let saltSize = 32
    static let proofSize = SHA256.Digest.byteCount

    struct HostCredentials {
        let code: String
        let salt: [UInt8]
        let verifier: SRPKey

        init(code: String = String(format: "%06d", Int.random(in: 0...999_999))) {
            self.code = code
            let value = SRPClient(configuration: ListeningPairing.configuration).generateSaltAndVerifier(
                username: ListeningPairing.identity, password: code, saltLength: ListeningPairing.saltSize
            )
            salt = value.salt
            verifier = value.verifier
        }
    }

    static func digits(in input: String) -> String {
        String(input.utf8.filter { (48...57).contains($0) }.prefix(6).map { Character(UnicodeScalar($0)) })
    }
}

@MainActor
final class ListeningConnection {
    private static let maximumFrame = 1_048_576
    private static let maximumPendingBytes = 1_500_000
    private let connection: NWConnection
    enum Role {
        case host(ListeningPairing.HostCredentials)
        case guest(String)
    }

    private var role: Role?
    private var sendingKey: SymmetricKey?
    private var receivingKey: SymmetricKey?
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    private var pendingBytes = 0
    private var closed = false
    var onReady: (() -> Void)?
    var onMessage: ((ListeningMessage, Data) -> Void)?
    var onClose: ((String) -> Void)?

    init(_ connection: NWConnection, role: Role) {
        self.connection = connection
        self.role = role
    }

    private func completePairing(sharedSecret: SRPKey) {
        guard let role else { return }
        let key = SymmetricKey(data: sharedSecret.bytes)
        let host = Self.derive(key, direction: "host")
        let guest = Self.derive(key, direction: "guest")
        switch role {
        case .host: (sendingKey, receivingKey) = (host, guest)
        case .guest: (sendingKey, receivingKey) = (guest, host)
        }
        self.role = nil
        receiveHeader()
        onReady?()
    }

    private static func derive(_ key: SymmetricKey, direction: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("UnchartedOS LAN audio v2 \(direction)".utf8),
                               outputByteCount: 32)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    self.beginPairing()
                case .waiting where self.connection.currentPath?.unsatisfiedReason == .localNetworkDenied:
                    self.fail("Allow UnchartedOS to access the local network in System Settings.")
                case .failed(let error): self.fail(error.localizedDescription)
                case .cancelled: self.fail("The connection closed.")
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func beginPairing() {
        guard let role else { return }
        switch role {
        case .host(let credentials): pairHost(credentials)
        case .guest(let code): pairGuest(code)
        }
    }

    private func pairHost(_ credentials: ListeningPairing.HostCredentials) {
        let keySize = ListeningPairing.configuration.sizeN
        receive(ListeningPairing.magic.count + keySize) { [weak self] hello in
            guard let self else { return }
            guard hello.starts(with: ListeningPairing.magic) else {
                self.fail("Both Macs need the same Listen Together version.")
                return
            }
            let clientKey = SRPKey(Data(hello.dropFirst(ListeningPairing.magic.count)), padding: keySize)
            let server = SRPServer(configuration: ListeningPairing.configuration)
            let keys = server.generateKeys(verifier: credentials.verifier)
            do {
                let secret = try server.calculateSharedSecret(clientPublicKey: clientKey, serverKeys: keys,
                                                              verifier: credentials.verifier)
                self.sendPairingFrame(Data(credentials.salt + keys.public.bytes))
                self.receive(ListeningPairing.proofSize) { [weak self] proof in
                    guard let self else { return }
                    do {
                        let confirmation = try server.verifyClientProof(
                            proof: Array(proof), username: ListeningPairing.identity, salt: credentials.salt,
                            clientPublicKey: clientKey, serverPublicKey: keys.public, sharedSecret: secret
                        )
                        self.sendPairingFrame(Data(confirmation))
                        self.completePairing(sharedSecret: secret)
                    } catch {
                        // Send a fixed-length failure response so the guest can retry immediately.
                        self.sendPairingFrame(Data(repeating: 0, count: ListeningPairing.proofSize)) { [weak self] in
                            self?.fail("The guest entered an incorrect code.")
                        }
                    }
                }
            } catch {
                self.fail("The guest sent an invalid pairing request.")
            }
        }
    }

    private func pairGuest(_ code: String) {
        let keySize = ListeningPairing.configuration.sizeN
        let client = SRPClient(configuration: ListeningPairing.configuration)
        let keys = client.generateKeys()
        sendPairingFrame(ListeningPairing.magic + Data(keys.public.bytes))
        receive(ListeningPairing.saltSize + keySize) { [weak self] challenge in
            guard let self else { return }
            let salt = Array(challenge.prefix(ListeningPairing.saltSize))
            let hostKey = SRPKey(Data(challenge.dropFirst(ListeningPairing.saltSize)), padding: keySize)
            do {
                let secret = try client.calculateSharedSecret(username: ListeningPairing.identity, password: code,
                                                              salt: salt, clientKeys: keys, serverPublicKey: hostKey)
                let proof = client.calculateClientProof(username: ListeningPairing.identity, salt: salt,
                                                        clientPublicKey: keys.public, serverPublicKey: hostKey,
                                                        sharedSecret: secret)
                self.sendPairingFrame(Data(proof))
                self.receive(ListeningPairing.proofSize) { [weak self] confirmation in
                    guard let self else { return }
                    do {
                        try client.verifyServerProof(serverProof: Array(confirmation), clientProof: proof,
                                                     clientPublicKey: keys.public, sharedSecret: secret)
                        self.completePairing(sharedSecret: secret)
                    } catch {
                        self.fail("The code didn’t match. Check the host Mac and try again.")
                    }
                }
            } catch {
                self.fail("The host sent an invalid pairing response.")
            }
        }
    }

    private func sendPairingFrame(_ bytes: Data, onSent: (@MainActor () -> Void)? = nil) {
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                if let error { self.fail(error.localizedDescription) }
                else { onSent?() }
            }
        })
    }

    func send(_ kind: ListeningMessage, _ body: Data, onSent: (@MainActor () -> Void)? = nil) {
        guard !closed, let sendingKey else { return }
        var plaintext = Data([kind.rawValue])
        plaintext.append(body)
        guard let sealed = try? AES.GCM.seal(plaintext, using: sendingKey, authenticating: Self.sequence(sent)),
              let combined = sealed.combined, combined.count <= Self.maximumFrame else {
            fail("A session message could not be sent.")
            return
        }
        let size = combined.count + 4
        guard pendingBytes + size <= Self.maximumPendingBytes else {
            fail("The network could not keep up with playback.")
            return
        }
        sent += 1
        pendingBytes += size
        var length = UInt32(combined.count).bigEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }
        frame.append(combined)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                self.pendingBytes -= size
                if let error { self.fail(error.localizedDescription) }
                else { onSent?() }
            }
        })
    }

    func close() {
        guard !closed else { return }
        closed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func fail(_ reason: String) {
        guard !closed else { return }
        close()
        onClose?(reason)
    }

    private func receiveHeader() {
        receive(4) { [weak self] header in
            guard let self else { return }
            let length = Int(UInt32(bigEndian: header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
            guard (29...Self.maximumFrame).contains(length) else {
                self.fail("This device sent an invalid session message.")
                return
            }
            self.receive(length) { [weak self] sealed in
                guard let self else { return }
                guard let receivingKey = self.receivingKey,
                      let box = try? AES.GCM.SealedBox(combined: sealed),
                      let message = try? AES.GCM.open(box, using: receivingKey,
                                                     authenticating: Self.sequence(self.received)),
                      let first = message.first, let kind = ListeningMessage(rawValue: first) else {
                    self.fail("The other Mac sent a message that could not be authenticated.")
                    return
                }
                self.received += 1
                self.onMessage?(kind, Data(message.dropFirst()))
                self.receiveHeader()
            }
        }
    }

    private func receive(_ length: Int, completion: @escaping @MainActor (Data) -> Void) {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, _, error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                guard let data, data.count == length, error == nil else {
                    self.fail(error?.localizedDescription ?? "The other Mac left the session.")
                    return
                }
                completion(data)
            }
        }
    }

    private static func sequence(_ value: UInt64) -> Data {
        var bits = value.bigEndian
        return withUnsafeBytes(of: &bits) { Data($0) }
    }
}
