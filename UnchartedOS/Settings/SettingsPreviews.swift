import Foundation
import SwiftUI

struct LockScreenGlassPreview: View {
    let variant: LiquidGlassVariant

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .teal, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.16), in: .rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text("After the Rain").font(.subheadline.weight(.semibold))
                    Text("Lock-screen preview").font(.caption).foregroundStyle(.white.opacity(0.72))
                }
                Spacer()
                Image(systemName: "play.fill")
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(width: 260)
            .background {
                LiquidGlassBackground(variant: variant, cornerRadius: 20) { Color.clear }
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 94)
        .clipShape(.rect(cornerRadius: 14))
    }
}

struct LyricsSettingsPreview: View {
    let effect: LyricsEffect
    @State private var startedAt = Date()

    private static let lines = [
        makeLine(["Through ", "the ", "open ", "window"], at: 0),
        makeLine(["Morning ", "fills ", "the ", "room"], at: 2.4),
        makeLine(["Every ", "shadow ", "softens ", "slowly"], at: 4.8),
        makeLine(["As ", "the ", "light ", "comes ", "through"], at: 7.2)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let playbackTime = max(0, context.date.timeIntervalSince(startedAt)).truncatingRemainder(dividingBy: 9.6)
            LyricStack(lines: Self.lines, time: playbackTime, effect: effect)
        }
        .onAppear { startedAt = .now }
        .frame(height: 133)
        .accessibilityLabel("Animated lyrics preview")
    }

    private static func makeLine(_ pieces: [String], at start: TimeInterval) -> LyricLine {
        var line = LyricLine(timestamp: start, text: pieces.joined())
        line.words = pieces.enumerated().map { index, piece in
            let onset = start + Double(index) * 0.45
            return TimedLyricWord(text: piece, start: onset, end: onset + 0.40)
        }
        return line
    }
}
