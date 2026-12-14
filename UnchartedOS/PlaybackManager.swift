import AppKit
import Combine
import Foundation
import MediaRemoteAdapter

@MainActor
final class PlaybackManager: ObservableObject {
    @Published private(set) var track: TrackInfo.Payload?
    @Published private(set) var coverArtwork: NSImage?
    private(set) var coverPixelSize = 0
    private(set) var youtubeVideoID: String?
    @Published private var elapsed: TimeInterval = 0
    private var updatedAt = ProcessInfo.processInfo.systemUptime
    private let controller = MediaController()
    private var artworkLookup: Task<Void, Never>?
    private var hasVerifiedBrowserArtwork = false
    private var pendingTrackClear: Task<Void, Never>?
    private var listeningControls: ((ListeningCommand) -> Void)?
    private var localTrack: TrackInfo.Payload?
    var listeningOutputDelay: TimeInterval = 0
    var upgradesSpotifyArtwork = false {
        didSet {
            guard oldValue != upgradesSpotifyArtwork else { return }
            if spotifySource(for: track) != nil {
                if !upgradesSpotifyArtwork {
                    coverPixelSize = 0
                    coverArtwork = nil
                }
                refreshSpotifyArtwork()
            } else if listeningControls == nil, artworkBrowser(for: track)?.isBrave == true,
                      youtubeVideoID == nil {
                hasVerifiedBrowserArtwork = false
                coverPixelSize = 0
                coverArtwork = nil
                if let artwork = track?.artwork { useNowPlayingArtwork(artwork, for: track) }
                refreshArtwork()
            }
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
        if listeningControls != nil {
            localTrack = payload
            return
        }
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

    private func apply(_ payload: TrackInfo.Payload?, remoteVideoID: String? = nil, restoringLocalTrack: Bool = false) {
        let changedTrack = payload?.uniqueIdentifier != track?.uniqueIdentifier
            || payload?.bundleIdentifier != track?.bundleIdentifier || restoringLocalTrack
        let changedVideo = listeningControls != nil && remoteVideoID != youtubeVideoID
        if changedTrack || (changedVideo && youtubeVideoID != nil) {
            coverPixelSize = 0
            coverArtwork = nil
            hasVerifiedBrowserArtwork = false
        }
        if changedTrack || changedVideo { youtubeVideoID = remoteVideoID }
        if let artwork = payload?.artwork { useNowPlayingArtwork(artwork, for: payload) }
        let now = ProcessInfo.processInfo.systemUptime
        let previousPosition = changedTrack ? 0 : rawPosition(at: now)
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
        if changedTrack || changedVideo { refreshArtwork() }
    }

    private func useNowPlayingArtwork(_ image: NSImage, for payload: TrackInfo.Payload?) {
        guard spotifySource(for: payload) == nil else { return }
        if let browser = artworkBrowser(for: payload), browser.isBrave {
            guard !hasVerifiedBrowserArtwork,
                  !BrowserArtworkIcon.matches(image, bundleIdentifier: browser.rawValue) else { return }
            if let identifier = payload?.bundleIdentifier, identifier != browser.rawValue,
               BrowserArtworkIcon.matches(image, bundleIdentifier: identifier) { return }
        }
        keepLargerCover(image)
    }

    private func artworkBrowser(for payload: TrackInfo.Payload?) -> YouTubeArtwork.Browser? {
        .init(bundleIdentifier: payload?.bundleIdentifier, applicationName: payload?.applicationName)
    }

    private func keepLargerCover(_ image: NSImage, verifiedBrowserArtwork: Bool = false) {
        let pixels = image.representations.map { min($0.pixelsWide, $0.pixelsHigh) }.max() ?? 0
        if verifiedBrowserArtwork || coverArtwork == nil || pixels > coverPixelSize {
            if verifiedBrowserArtwork { hasVerifiedBrowserArtwork = true }
            coverPixelSize = pixels
            coverArtwork = image
        }
    }

    private func refreshArtwork() {
        if listeningControls == nil, let title = track?.title, spotifySource(for: track) == nil,
           let browser = artworkBrowser(for: track) {
            artworkLookup?.cancel()
            let expected = SpotifyArtwork.Track(title: title, artist: track?.artist, album: track?.album)
            artworkLookup = Task { [weak self] in
                // Brave can publish Now Playing before its tab title catches up after navigation.
                for attempt in 0..<(browser.isBrave ? 3 : 1) {
                    if attempt > 0 {
                        do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                    }
                    let id = await YouTubeArtwork.resolveVideo(title: title, browser: browser)
                    guard !Task.isCancelled else { return }
                    if let id {
                        self?.youtubeVideoID = id
                        await self?.loadYouTubeThumbnail(videoID: id)
                        return
                    }
                    if browser.isBrave, attempt == 0, self?.upgradesSpotifyArtwork == true,
                       let data = await SpotifyArtwork.load(for: expected, source: .browser(browser)),
                       !Task.isCancelled, let image = NSImage(data: data) {
                        self?.keepLargerCover(image, verifiedBrowserArtwork: true)
                        return
                    }
                }
            }
        } else if listeningControls != nil, let id = youtubeVideoID {
            artworkLookup?.cancel()
            artworkLookup = Task { [weak self] in await self?.loadYouTubeThumbnail(videoID: id) }
        } else {
            refreshSpotifyArtwork()
        }
    }

    private func loadYouTubeThumbnail(videoID: String) async {
        guard let data = await YouTubeArtwork.fetchThumbnail(videoID: videoID), !Task.isCancelled,
              youtubeVideoID == videoID, let image = NSImage(data: data) else { return }
        keepLargerCover(image, verifiedBrowserArtwork: artworkBrowser(for: track)?.isBrave == true)
    }

    private func refreshSpotifyArtwork() {
        artworkLookup?.cancel()
        artworkLookup = nil
        guard listeningControls == nil, upgradesSpotifyArtwork, let source = spotifySource(for: track),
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

    func beginListeningGuest(controls: @escaping (ListeningCommand) -> Void) {
        localTrack = track
        listeningControls = controls
        pendingTrackClear?.cancel()
        pendingTrackClear = nil
        apply(nil)
    }

    func endListeningGuest() {
        listeningControls = nil
        apply(localTrack, restoringLocalTrack: true)
        localTrack = nil
    }

    func applyListeningTrack(_ snapshot: ListeningTrack, hostNow: Double) {
        guard listeningControls != nil else { return }
        guard let title = snapshot.title else {
            if track != nil { apply(nil) }
            return
        }
        let rate = snapshot.playbackRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
        let advance = snapshot.isPlaying ? max(0, hostNow - snapshot.hostTime) * rate : 0
        let payload = TrackInfo.Payload(
            title: title, artist: snapshot.artist, album: snapshot.album,
            isPlaying: snapshot.isPlaying, durationMicros: max(0, snapshot.duration) * 1_000_000,
            elapsedTimeMicros: max(0, snapshot.position + advance) * 1_000_000,
            applicationName: snapshot.applicationName, bundleIdentifier: snapshot.bundleIdentifier, playbackRate: rate
        )
        let videoID = snapshot.youtubeVideoID.flatMap { YouTubeArtwork.isVideoID($0) ? $0 : nil }
        apply(payload, remoteVideoID: videoID)
        if let data = snapshot.artwork, let image = NSImage(data: data) {
            if artworkBrowser(for: payload)?.isBrave == true {
                useNowPlayingArtwork(image, for: payload)
            } else {
                keepLargerCover(image)
            }
        }
    }

    func position(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        max(0, rawPosition(at: uptime) - listeningOutputDelay * (track?.playbackRate ?? 1))
    }

    private func rawPosition(at uptime: TimeInterval) -> TimeInterval {
        let advance = isPlaying ? max(0, uptime - updatedAt) * (track?.playbackRate ?? 1) : 0
        let position = max(0, elapsed + advance)
        return duration > 0 ? min(position, duration) : position
    }

    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        if let listeningControls {
            listeningControls(.seek(seconds))
            return
        }
        elapsed = min(max(0, seconds), duration)
        updatedAt = ProcessInfo.processInfo.systemUptime
        controller.setTime(seconds: elapsed)
    }

    func togglePlayPause() {
        if let listeningControls { listeningControls(.playPause) } else { controller.togglePlayPause() }
    }

    func nextTrack() {
        if let listeningControls { listeningControls(.next) } else { controller.nextTrack() }
    }

    func previousTrack() {
        if let listeningControls { listeningControls(.previous) } else { controller.previousTrack() }
    }
}
