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
    private var updatedAt = ProcessInfo.processInfo.systemUptime
    private let controller = MediaController()
    private var artworkLookup: Task<Void, Never>?
    private var pendingTrackClear: Task<Void, Never>?
    var upgradesSpotifyArtwork = false {
        didSet {
            guard oldValue != upgradesSpotifyArtwork, spotifySource(for: track) != nil else { return }
            if !upgradesSpotifyArtwork {
                coverPixelSize = 0
                coverArtwork = nil
            }
            refreshSpotifyArtwork()
        }
    }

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

    func stop() {
        pendingTrackClear?.cancel()
        pendingTrackClear = nil
        artworkLookup?.cancel()
        controller.stopListening()
    }

    func update(_ payload: TrackInfo.Payload?) {
        guard let payload else {
            // Some players briefly clear Now Playing between tracks.
            guard track != nil, pendingTrackClear == nil else { return }
            pendingTrackClear = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(2500))
                } catch {
                    return
                }
                self?.pendingTrackClear = nil
                self?.apply(nil)
            }
            return
        }

        pendingTrackClear?.cancel()
        pendingTrackClear = nil
        apply(payload)
    }

    private func apply(_ payload: TrackInfo.Payload?) {
        let changedTrack = payload?.uniqueIdentifier != track?.uniqueIdentifier
            || payload?.bundleIdentifier != track?.bundleIdentifier
        if changedTrack {
            coverPixelSize = 0
            coverArtwork = nil
        }
        if spotifySource(for: payload) == nil, let artwork = payload?.artwork {
            keepLargerCover(artwork)
        }
        let now = ProcessInfo.processInfo.systemUptime
        let previousPosition = changedTrack ? 0 : position(at: now)
        if let reported = payload?.elapsedTimeMicros, reported.isFinite {
            let timestamp = payload?.timestampEpochMicros.flatMap { $0.isFinite && $0 > 0 ? $0 / 1_000_000 : nil }
            let sampleAge = timestamp.map { max(0, Date().timeIntervalSince1970 - $0) } ?? 0
            let advance = payload?.isPlaying == true ? sampleAge * (payload?.playbackRate ?? 1) : 0
            elapsed = max(0, reported / 1_000_000 + advance)
        } else {
            elapsed = previousPosition
        }
        updatedAt = now
        track = payload
        if changedTrack { refreshSpotifyArtwork() }
    }

    private func keepLargerCover(_ image: NSImage) {
        let pixels = image.representations.map { min($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
        if coverArtwork == nil || pixels > coverPixelSize {
            coverPixelSize = pixels
            coverArtwork = image
        }
    }

    private func refreshSpotifyArtwork() {
        artworkLookup?.cancel()
        artworkLookup = nil
        guard upgradesSpotifyArtwork, let source = spotifySource(for: track),
              let title = track?.title else { return }
        let expected = SpotifyArtwork.Track(title: title, artist: track?.artist, album: track?.album)

        artworkLookup = Task { [weak self] in
            guard let data = await SpotifyArtwork.load(for: expected, source: source), !Task.isCancelled,
                  let image = NSImage(data: data) else { return }
            self?.keepLargerCover(image)
        }
    }

    private func spotifySource(for payload: TrackInfo.Payload?) -> SpotifyArtwork.Source? {
        SpotifyArtwork.Source(bundleIdentifier: payload?.bundleIdentifier, applicationName: payload?.applicationName)
    }

    func position(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        let advance = isPlaying ? max(0, uptime - updatedAt) * (track?.playbackRate ?? 1) : 0
        let position = max(0, elapsed + advance)
        return duration > 0 ? min(position, duration) : position
    }

    func seek(to seconds: TimeInterval) {
        elapsed = min(max(0, seconds), duration)
        updatedAt = ProcessInfo.processInfo.systemUptime
        controller.setTime(seconds: elapsed)
    }

    func togglePlayPause() { controller.togglePlayPause() }
    func nextTrack() { controller.nextTrack() }
    func previousTrack() { controller.previousTrack() }
}
