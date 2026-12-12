import MediaRemoteAdapter
import SwiftUI

/// The strip stays at the same screen position when the artwork opens above it.
struct PlayerLayout: Equatable {
    let width: CGFloat
    var compactWidth: CGFloat { min(width, 352) }
    let artworkSize: CGFloat
    static let artworkGap: CGFloat = 20
    let bottom: CGFloat
    static let stripHeight: CGFloat = 128
    static let compactHeight: CGFloat = 144

    init(screen: CGRect) {
        width = max(0, min(448, screen.width - 32))
        bottom = screen.minY + min(160, screen.height * 0.17)
        let available = screen.minY + screen.height * 0.73 - bottom - Self.stripHeight
        artworkSize = max(0, min(screen.width * 0.72, screen.height * 0.47, available - Self.artworkGap))
    }

    func frame(in screen: CGRect, expanded: Bool) -> CGRect {
        let panelWidth = expanded ? max(width, artworkSize + 36) : compactWidth
        let height = expanded ? Self.stripHeight + artworkSize + Self.artworkGap + 8 : Self.compactHeight
        return CGRect(x: screen.midX - panelWidth / 2, y: bottom, width: panelWidth,
                      height: height).integral
    }
}

struct LockScreenPlayer: View {
    @ObservedObject var manager: PlaybackManager
    let layout: PlayerLayout
    var resize: (Bool) -> Void
    var setBackdrop: (Bool) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    private var canExpand: Bool { manager.coverArtwork != nil && layout.artworkSize >= 80 }
    private let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            if expanded {
                artworkStage
                    .padding(.top, 8)
                    .padding(.bottom, PlayerLayout.artworkGap)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.84, anchor: .bottom).combined(with: .opacity))
            }
            ZStack {
                if expanded {
                    expandedControls
                        .transition(.opacity)
                } else {
                    compactControls
                        .transition(.opacity)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .frame(height: expanded ? PlayerLayout.stripHeight : PlayerLayout.compactHeight)
            .frame(width: expanded ? layout.width : layout.compactWidth)
            .glassEffect(expanded ? .regular.tint(.black.opacity(0.24)) : .clear, in: shape)
            .background {
                if !expanded { shape.fill(.black.opacity(0.14)) }
            }
            .overlay {
                if !expanded {
                    shape.strokeBorder(
                        LinearGradient(stops: [
                            .init(color: .white.opacity(0.46), location: 0),
                            .init(color: .white.opacity(0.10), location: 0.43),
                            .init(color: .white.opacity(0.06), location: 0.62),
                            .init(color: .white.opacity(0.35), location: 1)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
            }
            .zIndex(1)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onChange(of: canExpand) { if !canExpand && expanded { toggleArtwork() } }
    }

    private var expandedControls: some View {
        VStack(spacing: 7) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(manager.track?.title ?? "Unknown Track")
                        .font(.system(size: 16, weight: .semibold))
                    Text(manager.track?.artist ?? manager.track?.album ?? "")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Show macOS Lock Screen", systemImage: "arrow.down.right.and.arrow.up.left", action: toggleArtwork)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.14), in: Circle())
                    .help("Show macOS Lock Screen")
            }

            if manager.duration > 0 {
                PlaybackScrubber(manager: manager, showsRemainingTime: true)
            }

            HStack(spacing: 24) {
                Button("Previous track", systemImage: "backward.fill", action: manager.previousTrack)
                    .frame(width: 40, height: 32)
                Button(action: manager.togglePlayPause) {
                    Image(systemName: manager.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .frame(width: 40, height: 32)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .accessibilityLabel(manager.isPlaying ? "Pause" : "Play")
                Button("Next track", systemImage: "forward.fill", action: manager.nextTrack)
                    .frame(width: 40, height: 32)
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .semibold))
        }
    }

    private var compactControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 13) {
                Button { toggleArtwork() } label: {
                    cover
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(alignment: .bottomTrailing) {
                            if canExpand {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .padding(4).background(.black.opacity(0.72), in: Circle())
                                    .padding(2)
                            }
                        }
                }
                .accessibilityLabel("Expand album artwork")
                .disabled(!canExpand)

                VStack(alignment: .leading, spacing: 4) {
                    if let source = manager.track?.applicationName, !source.isEmpty {
                        Text(source).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text(manager.track?.title ?? "Unknown Track")
                        .font(.system(size: 17, weight: .semibold))
                    Text(manager.track?.artist ?? manager.track?.album ?? "")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if manager.duration > 0 {
                PlaybackScrubber(manager: manager, showsRemainingTime: true)
            }

            HStack(spacing: 20) {
                Button(action: manager.previousTrack) {
                    Image(systemName: "backward.fill")
                        .frame(width: 42, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Previous track")

                Button(action: manager.togglePlayPause) {
                    Image(systemName: manager.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 48, height: 32)
                        .background(.white.opacity(0.13), in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityLabel(manager.isPlaying ? "Pause" : "Play")

                Button(action: manager.nextTrack) {
                    Image(systemName: "forward.fill")
                        .frame(width: 42, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Next track")
            }
            .font(.system(size: 15, weight: .semibold))
        }
        .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
    }

    private func toggleArtwork() {
        let opening = !expanded
        if opening { resize(true) }
        setBackdrop(opening)
        let motion: Animation = reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.44)
        withAnimation(motion, completionCriteria: .removed) {
            expanded = opening
        } completion: {
            if !expanded { resize(false) }
        }
    }

    private var cover: some View {
        Group {
            if let art = manager.coverArtwork {
                Image(nsImage: art).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.12))
            }
        }
    }

    private var artworkStage: some View {
        let sourceSize = CGFloat(manager.coverPixelSize) / displayScale
        let coverSize = min(layout.artworkSize, max(layout.artworkSize * 0.84, sourceSize))
        return Button(action: toggleArtwork) {
            ZStack {
                if let artwork = manager.coverArtwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(.rect(cornerRadius: 18))
                        .id(manager.track?.uniqueIdentifier)
                        .transition(.opacity)
                }
            }
            .frame(width: layout.artworkSize, height: layout.artworkSize, alignment: .bottom)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: manager.track?.uniqueIdentifier)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close expanded artwork")
    }
}

struct AlbumArtworkBackdrop: View {
    @ObservedObject var manager: PlaybackManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let artwork = manager.coverArtwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .blur(radius: 8, opaque: true)
                        .overlay {
                            LinearGradient(colors: [.black.opacity(0.44), .black.opacity(0.19), .black.opacity(0.51)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .id(manager.track?.uniqueIdentifier)
                        .transition(.opacity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(alignment: .top) {
                TimelineView(.everyMinute) { context in
                    let clockSize = min(110, geometry.size.height * 0.13)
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
                .padding(.top, geometry.size.height * 0.075)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: manager.track?.uniqueIdentifier)
        }
        .accessibilityHidden(true)
    }
}

private struct PlaybackScrubber: View {
    @ObservedObject var manager: PlaybackManager
    var showsRemainingTime = false
    @State private var seekPosition: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.2,
                                paused: !manager.isPlaying || seekPosition != nil)) { tick in
            let position = min(seekPosition ?? manager.position(at: tick.date), manager.duration)
            HStack(spacing: 8) {
                Text(Duration.seconds(position.rounded(.down)).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit().font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { position }, set: { seekPosition = $0 }),
                       in: 0...manager.duration) { editing in
                    if !editing, let seekPosition {
                        manager.seek(to: seekPosition)
                        self.seekPosition = nil
                    }
                }
                .controlSize(.mini)
                .tint(.white)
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
