import MediaRemoteAdapter
import SwiftUI

enum LyricsEffect: String, CaseIterable {
    static let preference = "expandedLyricsEffect"

    case stack = "Stack"
    case focus = "Focus"
    case glow = "Glow"
    case ripple = "Ripple"
}

struct ExpandedLyricsView: View {
    @ObservedObject var manager: PlaybackManager
    let service: LyricsService
    let isVisible: Bool

    private struct TrackQuery: Hashable {
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
        let source: String?
    }

    @State private var loaded: (query: TrackQuery, lines: [LyricLine])?
    @AppStorage(LyricsEffect.preference) private var effect: LyricsEffect = .stack
    @AppStorage("lyricsLeadMilliseconds") private var timingLead = 150

    private var query: TrackQuery? {
        guard let track = manager.track, let title = track.title, let artist = track.artist,
              !title.isEmpty, !artist.isEmpty else { return nil }
        return TrackQuery(title: title, artist: artist, album: track.album ?? "",
                          duration: manager.duration.rounded(), source: track.bundleIdentifier)
    }

    private var seekAction: ((TimeInterval) -> Void)? {
        guard isVisible, manager.duration > 0 else { return nil }
        return { seconds in manager.seek(to: seconds) }
    }

    var body: some View {
        let query = query
        Group {
            if let loaded, loaded.query == query {
                if loaded.lines.isEmpty {
                    status("Synced lyrics unavailable")
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30,
                                            paused: !isVisible || !manager.isPlaying)) { _ in
                        LyricStack(lines: loaded.lines,
                                   time: manager.position() + Double(timingLead) / 1000,
                                   effect: effect,
                                   onSeek: seekAction)
                    }
                    .id(loaded.query)
                }
            } else if query != nil {
                status("Finding lyrics…")
            } else {
                status("Synced lyrics unavailable")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .task(id: isVisible ? query : nil) {
            guard isVisible, let query, loaded?.query != query else { return }
            let result = try? await service.fetchLyrics(
                title: query.title, artist: query.artist, album: query.album, duration: query.duration
            )
            guard !Task.isCancelled else { return }
            loaded = (query, result?.isInstrumental == false ? result?.syncedLyrics ?? [] : [])
        }
    }

    private func status(_ message: String) -> some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.65))
    }

}

struct LyricStack: View {
    let lines: [LyricLine]
    let time: TimeInterval
    let effect: LyricsEffect
    var onSeek: ((TimeInterval) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let activeIndex = LRCParser.currentLyricIndex(for: time, in: lines)
        let visibleLines = lines.indices.filter { !lines[$0].text.isEmpty }
        let anchoredIndex = visibleLines.last(where: { $0 <= activeIndex }) ?? visibleLines.first

        return GeometryReader { geometry in
            let fontSize = min(46, max(23, geometry.size.width * 0.073))
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .center, spacing: fontSize * 0.46) {
                        ForEach(visibleLines, id: \.self) { index in
                            lyricRowButton(lines[index], isCurrent: index == activeIndex, fontSize: fontSize)
                                .id(index)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, geometry.size.height * 0.27)
                    .padding(.bottom, geometry.size.height * 0.52)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(true)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: 0.16),
                        .init(color: .white, location: 0.79),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .onAppear {
                    if let anchoredIndex { scroll.scrollTo(anchoredIndex, anchor: lyricAnchor) }
                }
                .onChange(of: anchoredIndex) { previous, current in
                    guard let current else { return }
                    let adjacent = previous.map { abs(current - $0) <= 2 } ?? false
                    withAnimation(!reduceMotion && adjacent ? .smooth(duration: 0.43) : nil) {
                        scroll.scrollTo(current, anchor: lyricAnchor)
                    }
                }
            }
        }
    }

    private var lyricAnchor: UnitPoint { UnitPoint(x: 0.5, y: 0.38) }

    @ViewBuilder
    private func lyricRowButton(_ line: LyricLine, isCurrent: Bool, fontSize: CGFloat) -> some View {
        if let onSeek {
            Button {
                onSeek(line.timestamp)
            } label: {
                lyricRow(line, isCurrent: isCurrent, fontSize: fontSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(line.text)
            .accessibilityHint("Jumps to this line in the song")
        } else {
            lyricRow(line, isCurrent: isCurrent, fontSize: fontSize)
        }
    }

    private func lyricRow(_ line: LyricLine, isCurrent: Bool, fontSize: CGFloat) -> some View {
        let active = isCurrent && (line.end.map { time < $0 } ?? true)
        let glow = active && (effect == .glow || effect == .ripple)
        let onset = line.words.last(where: { $0.start <= time })?.start ?? line.timestamp
        let pulse = reduceMotion ? 0 : max(0, 1 - (time - onset) / 0.32)

        return lyricText(line)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .textRenderer(LyricWordRenderer(time: time, active: active,
                                           restingOpacity: effect == .focus ? 0.24 : 0.50,
                                           ripple: effect == .ripple && !reduceMotion,
                                           sweepsWords: !reduceMotion))
            .scaleEffect(effect == .focus && !active ? 0.95 : 1)
            .blur(radius: effect == .focus && !active ? 1 : 0)
            .shadow(color: .white.opacity(glow ? 0.15 + 0.37 * pulse : 0), radius: 10)
            .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: active)
            .accessibilityLabel(line.text)
    }

    private func lyricText(_ line: LyricLine) -> Text {
        guard !line.words.isEmpty else { return Text(verbatim: line.text) }
        return line.words.indices.reduce(Text(verbatim: "")) { result, index in
            let word = line.words[index]
            let nextStart = line.words.indices.contains(index + 1) ? line.words[index + 1].start : line.end
            let fragment = Text(verbatim: word.text)
                .customAttribute(WordTiming(start: word.start, end: word.end ?? nextStart))
            return Text("\(result)\(fragment)")
        }
    }
}

private struct WordTiming: TextAttribute {
    let start: TimeInterval
    let end: TimeInterval?
}

private struct LyricWordRenderer: TextRenderer {
    let time: TimeInterval
    let active: Bool
    let restingOpacity: Double
    let ripple: Bool
    let sweepsWords: Bool

    var displayPadding: EdgeInsets { EdgeInsets(top: 5, leading: 2, bottom: 3, trailing: 2) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                var ink = context
                guard active, let word = run[WordTiming.self] else {
                    ink.opacity *= active ? 1 : restingOpacity
                    ink.draw(run)
                    continue
                }

                let delta = time - word.start
                if ripple, delta >= 0, delta < 0.26 {
                    ink.translateBy(x: 0, y: -4 * sin(.pi * delta / 0.26))
                }
                let progress: Double
                if delta < 0 {
                    progress = 0
                } else if sweepsWords, let end = word.end, end > word.start {
                    progress = min(1, delta / min(0.20, end - word.start))
                } else {
                    progress = 1
                }

                if progress < 1 {
                    var muted = ink
                    muted.opacity *= delta >= 0 ? 0.74 : 0.40
                    muted.draw(run)
                }
                if progress > 0 {
                    if progress < 1 {
                        let rect = run.typographicBounds.rect.insetBy(dx: 0, dy: -5)
                        let width = rect.width * progress
                        let x = run.layoutDirection == .rightToLeft ? rect.maxX - width : rect.minX
                        ink.clip(to: Path(CGRect(x: x, y: rect.minY, width: width, height: rect.height)))
                    }
                    ink.draw(run)
                }
            }
        }
    }
}
