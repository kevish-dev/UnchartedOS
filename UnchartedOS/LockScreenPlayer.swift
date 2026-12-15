import MediaRemoteAdapter
import SwiftUI

/// Sizes the player in logical points for the display it appears on.
struct PlayerLayout: Equatable {
    private let desktopVisibleFrame: CGRect?
    private let desktopCompactOrigin: CGPoint?
    let width: CGFloat
    private let screen: CGRect
    var isDesktop: Bool { desktopVisibleFrame != nil }
    let lyricsColumnWidth: CGFloat
    let lyricsPlayerWidth: CGFloat
    static let lyricsGap: CGFloat = 40
    var compactWidth: CGFloat { max(0, min(336, (desktopVisibleFrame?.width ?? screen.width) - 32)) }
    let artworkSize: CGFloat
    static let artworkGap: CGFloat = 20
    let bottom: CGFloat
    let compactBottom: CGFloat
    static let stripHeight: CGFloat = 108
    static let lyricsStripHeight: CGFloat = 126
    static let compactHeight: CGFloat = 150
    static let compactCoverSize: CGFloat = 50
    static let compactCoverInset: CGFloat = 16

    init(screen: CGRect, desktopVisibleFrame: CGRect? = nil, desktopCompactOrigin: CGPoint? = nil) {
        self.screen = screen
        self.desktopVisibleFrame = desktopVisibleFrame
        self.desktopCompactOrigin = desktopCompactOrigin
        let largeDisplayAllowance = min(96, max(0, screen.height - 1000) * 0.16)
        width = max(0, min(356 + largeDisplayAllowance / 2, screen.width - 32))
        let availableColumnWidth = max(0, screen.width - Self.lyricsGap - 64) / 2
        lyricsColumnWidth = min(620 + largeDisplayAllowance, availableColumnWidth)
        lyricsPlayerWidth = min(420 + largeDisplayAllowance, lyricsColumnWidth)
        if let desktopVisibleFrame {
            let maxArtworkHeight = desktopVisibleFrame.height - Self.lyricsStripHeight - Self.artworkGap - 48
            artworkSize = max(0, min(screen.width * 0.72, screen.height * 0.52, maxArtworkHeight))
            bottom = desktopVisibleFrame.midY - (artworkSize + Self.lyricsStripHeight + Self.artworkGap) / 2
            let cornerInset = min(24, max(0, desktopVisibleFrame.height - Self.compactHeight))
            compactBottom = desktopVisibleFrame.minY + cornerInset
        } else {
            bottom = screen.minY + min(160, screen.height * 0.17)
            let signInClearance = min(280, max(224, screen.height * 0.26), screen.height * 0.39)
            compactBottom = screen.minY + signInClearance
            let available = screen.minY + screen.height * 0.73 - bottom - Self.stripHeight
            artworkSize = max(0, min(screen.width * 0.72, screen.height * 0.47, available - Self.artworkGap))
        }
    }

    private var desktopCompactFrame: CGRect? {
        guard let visible = desktopVisibleFrame else { return nil }
        let inset = min(24, max(0, (visible.width - compactWidth) / 2))
        let rightEdge = visible.maxX - compactWidth
        let topEdge = max(visible.minY, visible.maxY - Self.compactHeight)
        let origin = desktopCompactOrigin ?? CGPoint(x: rightEdge - inset, y: compactBottom)
        let x = min(max(origin.x, visible.minX), rightEdge)
        let y = min(max(origin.y, visible.minY), topEdge)
        return CGRect(x: x, y: y, width: compactWidth, height: Self.compactHeight).integral
    }

    func desktopCardOrigins(in bounds: CGRect) -> (compact: CGPoint, expanded: CGPoint)? {
        guard bounds.height > Self.compactHeight, let compact = desktopCompactFrame else { return nil }
        return (
            CGPoint(x: bounds.minX + compact.midX - screen.minX, y: bounds.maxY - (compact.minY - screen.minY)),
            CGPoint(x: bounds.midX, y: bounds.maxY - (bottom - screen.minY))
        )
    }

    func frame(in screen: CGRect, expanded: Bool, lyrics: Bool = false) -> CGRect {
        if let desktopCompactFrame { return expanded ? screen : desktopCompactFrame }
        let artworkWidth = max(width, artworkSize + 36)
        let lyricsPanelWidth = lyricsColumnWidth * 2 + Self.lyricsGap + 24
        let panelWidth = expanded ? max(artworkWidth, lyrics ? lyricsPanelWidth : 0) : compactWidth
        let expandedHeight = max(Self.stripHeight + artworkSize + Self.artworkGap + 8,
                                 compactBottom - bottom + Self.compactHeight)
        return CGRect(x: screen.midX - panelWidth / 2, y: expanded ? bottom : compactBottom,
                      width: panelWidth, height: expanded ? expandedHeight : Self.compactHeight).integral
    }
}

struct NowPlayingPlayer: View {
    @ObservedObject var manager: PlaybackManager
    let layout: PlayerLayout
    let lyricsService: LyricsService
    var resize: (Bool, Bool) -> Void
    var setBackdrop: (Bool) -> Void = { _ in }
    @State private var expanded = false
    @State private var showsLyrics = false
    @AppStorage("expandedPlayerShowsLyrics") private var prefersLyrics = false
    @State private var transitionID = 0
    @AppStorage(LiquidGlassVariant.preferenceKey) private var glassVariant: LiquidGlassVariant = .defaultVariant
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    private var canExpand: Bool {
        layout.artworkSize >= 80 && (layout.isDesktop ? manager.track != nil : manager.coverArtwork != nil)
    }
    private var trackIdentity: [String?] {
        [manager.track?.bundleIdentifier, manager.track?.uniqueIdentifier]
    }

    private var expandedCoverSize: CGFloat {
        let sourceSize = CGFloat(manager.coverPixelSize) / displayScale
        return min(layout.artworkSize, max(layout.artworkSize * 0.84, sourceSize))
    }

    var body: some View {
        ArtworkTransitionLayout(player: layout, expandedCoverSize: expandedCoverSize,
                                progress: expanded ? 1 : 0, lyricsProgress: showsLyrics ? 1 : 0) {
            controls
            Button(action: toggleArtwork) {
                GeometryReader { geometry in
                    cover
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipShape(.rect(cornerRadius: expanded ? 18 : 16))
                        .contentShape(.rect(cornerRadius: expanded ? 18 : 16))
                }
            }
            .accessibilityLabel(expanded ? (layout.isDesktop ? "Return to mini player" : "Show macOS Lock Screen") : "Expand album artwork")
            .disabled(!canExpand && !expanded)

            ExpandedLyricsView(manager: manager, service: lyricsService, isVisible: showsLyrics)
                .opacity(showsLyrics ? 1 : 0)
                .accessibilityHidden(!showsLyrics)
                .allowsHitTesting(showsLyrics)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background {
            if layout.isDesktop && expanded {
                AlbumArtworkBackdrop(manager: manager, showsClock: false)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onChange(of: layout.artworkSize) { if layout.artworkSize < 80 && expanded { toggleArtwork() } }
    }

    private var controls: some View {
        VStack(spacing: showsLyrics ? 8 : (expanded ? 5 : 8)) {
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: expanded ? 3 : 2) {
                    Text(manager.track?.title ?? (manager.track == nil ? "Nothing playing" : "Unknown Track"))
                        .font(.system(size: showsLyrics ? 17 : (expanded ? 15 : 12), weight: .semibold))
                    Text(manager.track?.artist ?? manager.track?.album ?? "")
                        .font(expanded ? .subheadline : .system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .id(trackIdentity)
                .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: trackIdentity)
            .frame(maxWidth: .infinity, minHeight: expanded ? 32 : PlayerLayout.compactCoverSize, alignment: .leading)
            .overlay {
                if layout.isDesktop && !expanded {
                    DesktopPlayerDragArea()
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, expanded ? 0 : PlayerLayout.compactCoverSize + 16)
            .padding(.trailing, expanded ? 32 : 0)
            .overlay(alignment: .trailing) {
                Button(action: toggleLyrics) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(showsLyrics ? 0.22 : 0.10), in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(showsLyrics ? "Hide lyrics" : "Show lyrics")
                .accessibilityAddTraits(showsLyrics ? .isSelected : [])
                .opacity(expanded ? 1 : 0)
                .disabled(!expanded)
                .accessibilityHidden(!expanded)
            }

            PlaybackScrubber(manager: manager, showsRemainingTime: true, quietTrack: !expanded)
                .frame(height: 17)
                .opacity(manager.duration > 0 ? 1 : 0)
                .disabled(manager.duration <= 0)
                .accessibilityHidden(manager.duration <= 0)

            HStack(spacing: showsLyrics ? 17 : (expanded ? 12 : 14)) {
                Button(action: manager.previousTrack) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: expanded && !showsLyrics ? 15 : 18, weight: .semibold))
                        .frame(width: expanded ? 32 : 36, height: expanded && !showsLyrics ? 30 : 36)
                        .contentShape(Circle())
                }
                .buttonStyle(TransportFeedback(enabled: !expanded, direction: -1))
                .accessibilityLabel("Previous track")

                Button(action: manager.togglePlayPause) {
                    Image(systemName: manager.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .font(.system(size: expanded && !showsLyrics ? 18 : 22, weight: .semibold))
                        .frame(width: 36, height: expanded && !showsLyrics ? 30 : 36)
                        .contentShape(Circle())
                }
                .buttonStyle(TransportFeedback(enabled: !expanded, direction: 0))
                .accessibilityLabel(manager.isPlaying ? "Pause" : "Play")

                Button(action: manager.nextTrack) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: expanded && !showsLyrics ? 15 : 18, weight: .semibold))
                        .frame(width: expanded ? 32 : 36, height: expanded && !showsLyrics ? 30 : 36)
                        .contentShape(Circle())
                }
                .buttonStyle(TransportFeedback(enabled: !expanded, direction: 1))
                .accessibilityLabel("Next track")
            }
            .font(.system(size: 15, weight: .semibold))
            .disabled(manager.track == nil)
            .opacity(manager.track == nil ? 0.45 : 1)
        }
        .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
        .padding(.horizontal, expanded ? 16 : PlayerLayout.compactCoverInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LiquidGlassBackground(variant: glassVariant, cornerRadius: expanded ? 27 : 24) {
                Color.clear
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func toggleArtwork() {
        let opening = !expanded
        let lyrics = opening && prefersLyrics
        if opening { resize(true, lyrics) }
        setBackdrop(opening)
        transition(toExpanded: opening, lyrics: lyrics)
    }

    private func toggleLyrics() {
        guard expanded else { return }
        let lyrics = !showsLyrics
        prefersLyrics = lyrics
        if lyrics { resize(true, true) }
        transition(toExpanded: true, lyrics: lyrics)
    }

    private func transition(toExpanded: Bool, lyrics: Bool) {
        transitionID += 1
        let id = transitionID
        let motion: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.44)
        withAnimation(motion, completionCriteria: .removed) {
            expanded = toExpanded
            showsLyrics = lyrics
        } completion: {
            guard transitionID == id else { return }
            if !lyrics { resize(toExpanded, false) }
        }
    }

    private var cover: some View {
        ZStack {
            Group {
                if let art = manager.coverArtwork {
                    Image(nsImage: art).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "music.note").frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.12))
                }
            }
            .id(manager.coverArtwork.map(ObjectIdentifier.init))
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25),
                   value: manager.coverArtwork.map(ObjectIdentifier.init))
    }
}

private struct TransportFeedback: ButtonStyle {
    let enabled: Bool
    let direction: CGFloat
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(enabled && hovered ? 0.12 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.91 : 1)
            .offset(x: enabled && configuration.isPressed && !reduceMotion ? direction * 4 : 0)
            .animation(reduceMotion ? nil : .smooth(duration: 0.20), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            .onHover { hovered = $0 }
    }
}

/// Both directions interpolate the same rectangles relative to the panel's bottom center.
private struct ArtworkTransitionLayout: Layout {
    let player: PlayerLayout
    let expandedCoverSize: CGFloat
    var progress: CGFloat
    var lyricsProgress: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, lyricsProgress) }
        set {
            progress = newValue.first
            lyricsProgress = newValue.second
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(
            by: CGSize(width: player.compactWidth, height: PlayerLayout.compactHeight)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columnOffset = (player.lyricsColumnWidth + PlayerLayout.lyricsGap) / 2
        let lyricsOffset = columnOffset * lyricsProgress
        let expandedWidth = player.width + (player.lyricsPlayerWidth - player.width) * lyricsProgress
        let cardWidth = interpolate(player.compactWidth, expandedWidth)
        let extraHeight = PlayerLayout.lyricsStripHeight - PlayerLayout.stripHeight
        let expandedHeight = PlayerLayout.stripHeight + extraHeight * lyricsProgress
        let cardHeight = interpolate(PlayerLayout.compactHeight, expandedHeight)
        // An expanded window has room for both vertical positions. Interpolate there
        // so changing the AppKit window frame does not move the compact card.
        let playerCenterX: CGFloat
        let cardBottom: CGFloat
        if let desktop = player.desktopCardOrigins(in: bounds) {
            playerCenterX = interpolate(desktop.compact.x, desktop.expanded.x - lyricsOffset)
            cardBottom = interpolate(desktop.compact.y, desktop.expanded.y)
        } else {
            let compactInset = min(max(0, player.compactBottom - player.bottom),
                                   max(0, bounds.height - PlayerLayout.compactHeight))
            playerCenterX = bounds.midX - lyricsOffset
            cardBottom = bounds.maxY - interpolate(compactInset, 0)
        }
        subviews[0].place(at: CGPoint(x: playerCenterX, y: cardBottom), anchor: .bottom,
                          proposal: ProposedViewSize(width: cardWidth, height: cardHeight))

        let maxSideCover = max(0, min(player.lyricsPlayerWidth, player.artworkSize - extraHeight))
        let sideCoverSize = min(maxSideCover, max(expandedCoverSize, maxSideCover * 0.93))
        let coverSize = interpolate(PlayerLayout.compactCoverSize, expandedCoverSize + (sideCoverSize - expandedCoverSize) * lyricsProgress)
        let compactCoverCenter = -player.compactWidth / 2
            + PlayerLayout.compactCoverInset + PlayerLayout.compactCoverSize / 2
        let coverCenterX = playerCenterX + interpolate(compactCoverCenter, 0)
        let coverBottomInset = interpolate(PlayerLayout.compactHeight - PlayerLayout.compactCoverInset - PlayerLayout.compactCoverSize,
                                           expandedHeight + PlayerLayout.artworkGap)
        subviews[1].place(at: CGPoint(x: coverCenterX, y: cardBottom - coverBottomInset), anchor: .bottom,
                          proposal: ProposedViewSize(width: coverSize, height: coverSize))

        let lyricsCenter = bounds.midX + columnOffset
        let availableLyricsHeight = max(0, bounds.height - 8)
        let lyricsHeight = player.isDesktop
            ? min(availableLyricsHeight, player.artworkSize + PlayerLayout.lyricsStripHeight + 72)
            : availableLyricsHeight
        subviews[2].place(at: CGPoint(x: lyricsCenter + 24 * (1 - lyricsProgress), y: bounds.midY),
                          anchor: .center,
                          proposal: ProposedViewSize(width: player.lyricsColumnWidth, height: lyricsHeight))
    }

    private func interpolate(_ compact: CGFloat, _ expanded: CGFloat) -> CGFloat {
        compact + (expanded - compact) * progress
    }
}

struct AlbumArtworkBackdrop: View {
    @ObservedObject var manager: PlaybackManager
    var showsClock = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let artwork = manager.coverArtwork {
                    MovingAlbumArtwork(artwork: artwork, size: geometry.size,
                                       isMoving: manager.isPlaying && !reduceMotion,
                                       reduceMotion: reduceMotion)
                        .id(manager.track?.uniqueIdentifier)
                        .transition(.opacity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(alignment: .top) {
                if showsClock {
                    clock(height: geometry.size.height)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: manager.track?.uniqueIdentifier)
        }
        .accessibilityHidden(true)
    }

    private func clock(height: CGFloat) -> some View {
        TimelineView(.everyMinute) { context in
            let clockSize = min(110, height * 0.13)
            VStack(spacing: 2) {
                Text(context.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .font(.system(size: clockSize * 0.21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: clockSize, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .tracking(-clockSize * 0.045)
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        }
        .padding(.top, height * 0.075)
    }
}

private struct MovingAlbumArtwork: View {
    let artwork: NSImage
    let size: CGSize
    let isMoving: Bool
    let reduceMotion: Bool
    @State private var startedAt: ContinuousClock.Instant?
    @State private var elapsed = Duration.zero

    var body: some View {
        TimelineView(.animation(paused: !isMoving)) { _ in
            let time = elapsed + (startedAt?.duration(to: .now) ?? .zero)
            let seconds = Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
            let phase = reduceMotion ? 0 : seconds * (2 * .pi / 32)
            let span = max(size.width, size.height)
            let tilt = 2.2 * min(size.width, size.height) / max(1, span)

            ZStack {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 11, opaque: true)
                    .scaleEffect(reduceMotion ? 1 : 1.16 + 0.025 * sin(2 * phase))
                    .rotationEffect(.degrees(tilt * sin(phase)))
                    .offset(x: size.width * 0.034 * sin(phase),
                            y: size.height * 0.027 * sin(2 * phase))

                RadialGradient(
                    colors: [.white.opacity(0.13), .clear],
                    center: UnitPoint(x: 0.50 + 0.25 * sin(phase), y: 0.34 - 0.11 * cos(phase)),
                    startRadius: 0,
                    endRadius: span * 0.62
                )
                .blendMode(.softLight)

                RadialGradient(colors: [.clear, .black.opacity(0.43)],
                               center: .center, startRadius: span * 0.19, endRadius: span * 0.64)
                LinearGradient(colors: [.black.opacity(0.37), .black.opacity(0.12), .black.opacity(0.45)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .onChange(of: isMoving, initial: true) {
            let now = ContinuousClock.now
            if isMoving {
                startedAt = now
            } else if let start = startedAt {
                elapsed += start.duration(to: now)
                startedAt = nil
            }
        }
    }
}

private struct PlaybackScrubber: View {
    @ObservedObject var manager: PlaybackManager
    var showsRemainingTime = false
    var quietTrack = false
    @State private var isHovering = false
    @State private var seekPosition: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.2,
                                paused: !manager.isPlaying || seekPosition != nil)) { _ in
            let position = min(seekPosition ?? manager.position(), manager.duration)
            HStack(spacing: 8) {
                Text(Duration.seconds(position.rounded(.down)).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit().font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { position }, set: { seekPosition = $0 }),
                       in: 0...max(manager.duration, 1)) { editing in
                    if !editing, let seekPosition {
                        manager.seek(to: seekPosition)
                        self.seekPosition = nil
                    }
                }
                .controlSize(.mini)
                .tint(.white.opacity(quietTrack && !isHovering && seekPosition == nil ? 0.62 : 1))
                .onHover { isHovering = $0 }
                .accessibilityLabel("Playback position")
                if showsRemainingTime {
                    let remaining = max(0, manager.duration - position)
                    Text("−" + Duration.seconds(remaining.rounded(.down)).formatted(.time(pattern: .minuteSecond)))
                        .monospacedDigit().font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: manager.track?.uniqueIdentifier) { seekPosition = nil }
    }
}
