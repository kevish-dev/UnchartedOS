import AVFAudio
import CoreAudio
import CryptoKit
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

    func testInvitationRoundTripsAndRejectsInvalidInput() {
        let key = SymmetricKey(size: .bits256)
        let invitation = ListeningInvite(address: "192.168.1.2", port: 4812, key: key)
        XCTAssertEqual(ListeningInvite(invitation.text)?.text, invitation.text)
        XCTAssertNil(ListeningInvite("192.168.1.2:0:" + invitation.text))
        XCTAssertNil(ListeningInvite("192.168.1.2:4812:AA=="))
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
    func testEncryptedFramesRoundTripOverTCP() async throws {
        let key = SymmetricKey(size: .bits256)
        let listener = try NWListener(using: .tcp)
        let exchanged = expectation(description: "Both peers received the encrypted payloads")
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
                let peer = ListeningConnection(connection, key: key, isHost: true)
                host = peer
                peer.onMessage = { [weak peer] kind, data in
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
                                                 key: key, isHost: false)
                guest = client
                client.onReady = { [weak client] in client?.send(.audio, sent) }
                client.onMessage = { kind, data in
                    XCTAssertEqual(kind, .pong)
                    XCTAssertEqual(data, reply)
                    exchanged.fulfill()
                }
                client.start()
            }
        }
        listener.start(queue: .main)
        await fulfillment(of: [exchanged], timeout: 5)
    }
}
