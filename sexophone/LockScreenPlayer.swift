import MediaRemoteAdapter
import SwiftUI

/// The strip stays at the same screen position when the artwork opens above it.
struct PlayerLayout: Equatable {
    let width: CGFloat
    let artworkHeight: CGFloat
    let bottom: CGFloat
    static let stripHeight: CGFloat = 128

    init(screen: CGRect) {
        width = min(448, screen.width - 32)
        bottom = screen.minY + min(176, screen.height * 0.22)
        let available = screen.minY + screen.height * 0.73 - bottom - Self.stripHeight
        artworkHeight = max(0, min(available, 328))
    }

    func frame(in screen: CGRect, expanded: Bool) -> CGRect {
        CGRect(x: screen.midX - width / 2, y: bottom, width: width,
               height: Self.stripHeight + (expanded ? artworkHeight : 0)).integral
    }
}

struct LockScreenPlayer: View {
    @ObservedObject var manager: PlaybackManager
    let layout: PlayerLayout
    var resize: (Bool) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canExpand: Bool { manager.track?.artwork != nil && layout.artworkHeight >= 80 }
    private let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            if expanded {
                artworkStage
                    .frame(height: layout.artworkHeight)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            VStack(spacing: 10) {
                HStack(spacing: 13) {
                    Button { toggleArtwork() } label: {
                        cover
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .overlay(alignment: .bottomTrailing) {
                                if canExpand {
                                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .padding(4).background(.black.opacity(0.72), in: Circle())
                                        .padding(2)
                                }
                            }
                    }
                    .accessibilityLabel(expanded ? "Collapse album artwork" : "Expand album artwork")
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

                    Button(action: manager.togglePlayPause) {
                        Image(systemName: manager.isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 42, height: 42)
                            .background(.white.opacity(0.15), in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(manager.isPlaying ? "Pause" : "Play")
                }
                HStack(spacing: 10) {
                    if manager.duration > 0 {
                        PlaybackScrubber(manager: manager)
                    } else {
                        Spacer()
                    }
                    Button("Previous track", systemImage: "backward.fill", action: manager.previousTrack)
                    Button("Next track", systemImage: "forward.fill", action: manager.nextTrack)
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 14, weight: .medium))
                .controlSize(.small)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .frame(height: PlayerLayout.stripHeight)
            .zIndex(1)
        }
        .frame(width: layout.width)
        .background(.black.opacity(0.42))
        .glassEffect(.regular, in: shape)
        .clipShape(shape)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onChange(of: canExpand) { if !canExpand && expanded { toggleArtwork() } }
    }

    private func toggleArtwork() {
        let opening = !expanded
        if opening { resize(true) }
        let motion: Animation = reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.38)
        withAnimation(motion, completionCriteria: .removed) {
            expanded = opening
        } completion: {
            if !expanded { resize(false) }
        }
    }

    private var cover: some View {
        Group {
            if let art = manager.track?.artwork {
                Image(nsImage: art).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.12))
            }
        }
    }

    private var artworkStage: some View {
        GeometryReader { geometry in
            if let art = manager.track?.artwork {
                ZStack {
                    Image(nsImage: art).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped().blur(radius: 18, opaque: true).opacity(0.42)
                    Image(nsImage: art).resizable().scaledToFit().padding(12)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .id(manager.track?.uniqueIdentifier)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: manager.track?.uniqueIdentifier)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct PlaybackScrubber: View {
    @ObservedObject var manager: PlaybackManager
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
            }
        }
        .onChange(of: manager.track?.uniqueIdentifier) { seekPosition = nil }
    }
}
