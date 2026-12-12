import Combine
import Foundation
import MediaRemoteAdapter

@MainActor
final class PlaybackManager: ObservableObject {
    @Published private(set) var track: TrackInfo.Payload?
    @Published private var elapsed: TimeInterval = 0
    private var updatedAt = Date()
    private let controller = MediaController()

    var isPlaying: Bool { track?.isPlaying == true }
    var duration: TimeInterval { max(0, (track?.durationMicros ?? 0) / 1_000_000) }

    func start() {
        controller.onTrackInfoReceived = { [weak self] info in
            Task { @MainActor in self?.update(info?.payload) }
        }
        controller.onListenerTerminated = { [weak self] in
            Task { @MainActor in self?.update(nil) }
        }
        controller.startListening()
    }

    func stop() { controller.stopListening() }

    func update(_ payload: TrackInfo.Payload?) {
        elapsed = payload?.currentElapsedTime ?? (payload?.elapsedTimeMicros ?? 0) / 1_000_000
        updatedAt = Date()
        track = payload
    }

    func position(at date: Date) -> TimeInterval {
        let advance = isPlaying ? date.timeIntervalSince(updatedAt) * (track?.playbackRate ?? 1) : 0
        return min(max(0, elapsed + advance), duration)
    }

    func seek(to seconds: TimeInterval) {
        elapsed = min(max(0, seconds), duration)
        updatedAt = Date()
        controller.setTime(seconds: elapsed)
    }

    func togglePlayPause() { controller.togglePlayPause() }
    func nextTrack() { controller.nextTrack() }
    func previousTrack() { controller.previousTrack() }
}
