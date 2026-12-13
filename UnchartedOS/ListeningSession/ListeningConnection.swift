import AVFAudio
import CryptoKit
import Foundation
import Network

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
    case ping = 1, pong, audio, track, command, ready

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

nonisolated struct ListeningInvite {
    let address: String
    let port: NWEndpoint.Port
    let key: SymmetricKey

    init(address: String, port: NWEndpoint.Port, key: SymmetricKey) {
        self.address = address
        self.port = port
        self.key = key
    }

    init?(_ invite: String) {
        let fields = invite.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", maxSplits: 2)
        guard fields.count == 3, IPv4Address(String(fields[0])) != nil,
              let rawPort = UInt16(fields[1]), rawPort != 0, let port = NWEndpoint.Port(rawValue: rawPort),
              let bytes = Data(base64Encoded: String(fields[2])), bytes.count == 32 else { return nil }
        self.init(address: String(fields[0]), port: port, key: SymmetricKey(data: bytes))
    }

    var text: String {
        let encodedKey = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return "\(address):\(port.rawValue):\(encodedKey)"
    }
}

@MainActor
final class ListeningConnection {
    private static let maximumFrame = 1_048_576
    private static let maximumPendingBytes = 1_500_000
    private let connection: NWConnection
    private let sendingKey: SymmetricKey
    private let receivingKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    private var pendingBytes = 0
    private var closed = false
    var onReady: (() -> Void)?
    var onMessage: ((ListeningMessage, Data) -> Void)?
    var onClose: ((String) -> Void)?

    init(_ connection: NWConnection, key: SymmetricKey, isHost: Bool) {
        self.connection = connection
        let host = Self.derive(key, direction: "host")
        let guest = Self.derive(key, direction: "guest")
        sendingKey = isHost ? host : guest
        receivingKey = isHost ? guest : host
    }

    private static func derive(_ key: SymmetricKey, direction: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("UnchartedOS LAN audio v1 \(direction)".utf8),
                               outputByteCount: 32)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    self.receiveHeader()
                    self.onReady?()
                case .failed(let error): self.fail(error.localizedDescription)
                case .cancelled: self.fail("The connection closed.")
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    func send(_ kind: ListeningMessage, _ body: Data) {
        guard !closed else { return }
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
                guard let self else { return }
                self.pendingBytes -= size
                if let error { self.fail(error.localizedDescription) }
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
                guard let box = try? AES.GCM.SealedBox(combined: sealed),
                      let message = try? AES.GCM.open(box, using: self.receivingKey,
                                                     authenticating: Self.sequence(self.received)),
                      let first = message.first, let kind = ListeningMessage(rawValue: first) else {
                    self.fail("The invitation did not authenticate this device.")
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
