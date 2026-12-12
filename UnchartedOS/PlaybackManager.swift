import AppKit
import Combine
import Foundation
import MediaRemoteAdapter

@MainActor
final class PlaybackManager: ObservableObject {
    @Published private(set) var track: TrackInfo.Payload?
    @Published private(set) var coverArtwork: NSImage?
    private(set) var coverPixelSize = 0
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
        if payload?.uniqueIdentifier != track?.uniqueIdentifier || payload?.bundleIdentifier != track?.bundleIdentifier {
            coverArtwork = nil
            coverPixelSize = 0
        }
        if let artwork = payload?.artwork {
            let pixels = artwork.representations.map { min($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
            if coverArtwork == nil || pixels > coverPixelSize {
                coverArtwork = artwork
                coverPixelSize = pixels
            }
        }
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
