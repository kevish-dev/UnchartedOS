import SwiftUI

@main
struct UnchartedOSApp: App {
    @NSApplicationDelegateAdaptor(LockScreenController.self) private var player

    var body: some Scene {
        MenuBarExtra("UnchartedOS", systemImage: "music.note") {
            SettingsLink { Text("Settings…") }
                .keyboardShortcut(",")
            Divider()
            Button("Quit UnchartedOS") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }

        Settings {
            PlayerSettings(player: player)
        }
    }
}

private struct PlayerSettings: View {
    @ObservedObject var player: LockScreenController
    @State private var choosingDisplays = false
    @AppStorage("atollGlassVariant") private var glassVariant: LiquidGlassVariant = .defaultVariant
    @AppStorage(LyricsEffect.preference) private var lyricsEffect: LyricsEffect = .stack
    @AppStorage("lyricsLeadMilliseconds") private var timingLead = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Show music on the lock screen", isOn: $player.isEnabled)
            Toggle("Keep display awake on the lock screen", isOn: $player.keepsDisplayAwake)
                .disabled(!player.isEnabled)
            Text("Keeps the display on while the music player is visible.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Show player on", selection: $player.displayMode) {
                ForEach(LockScreenDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            if player.displayMode == .selected {
                Button("Choose displays…") { choosingDisplays = true }
                    .disabled(player.displays.isEmpty)
                    .popover(isPresented: $choosingDisplays) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(player.displays) { display in
                                    Toggle(display.title, isOn: Binding(
                                        get: { player.selectedDisplayIDs.contains(display.id) },
                                        set: { player.setDisplay(display.id, selected: $0) }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                }
                            }
                        }
                        .frame(width: 280, height: CGFloat(min(max(1, player.displays.count), 6)) * 28)
                        .padding(12)
                    }
            }
            Picker("Player glass variant", selection: $glassVariant) {
                ForEach(LiquidGlassVariant.allCases) { variant in
                    Text("Variant \(variant.rawValue)").tag(variant)
                }
            }
            GlassSettingsPreview(variant: glassVariant)
            Picker("Lyrics effect", selection: $lyricsEffect) {
                ForEach(LyricsEffect.allCases, id: \.self) { effect in
                    Text(effect.rawValue).tag(effect)
                }
            }
            LyricsSettingsPreview(effect: lyricsEffect)
            Stepper(value: $timingLead, in: -1000...1000, step: 50) {
                Text(timingLead == 0
                     ? "Lyrics timing: On time"
                     : "Lyrics timing: \(abs(timingLead)) ms \(timingLead > 0 ? "earlier" : "later")")
            }
            Toggle("High-resolution Spotify artwork", isOn: $player.upgradesSpotifyArtwork)
            Text("Uses Spotify Automation permission to find the current cover.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 470)
    }
}


private struct GlassSettingsPreview: View {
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
                    Text("Glass preview").font(.caption).foregroundStyle(.white.opacity(0.72))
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

private struct LyricsSettingsPreview: View {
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
        .background(.linearGradient(colors: [.black, .indigo.opacity(0.82)],
                                    startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: .rect(cornerRadius: 14))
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
