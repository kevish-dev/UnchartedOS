import ServiceManagement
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

        Window("Listen Together", id: "listen-together") {
            ListeningSettings(session: player.listeningSession)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

private struct PlayerSettings: View {
    @ObservedObject var player: LockScreenController
    @Environment(\.openWindow) private var openWindow
    @State private var choosingDisplays = false
    @AppStorage("atollGlassVariant") private var glassVariant: LiquidGlassVariant = .defaultVariant
    @AppStorage(LyricsEffect.preference) private var lyricsEffect: LyricsEffect = .stack
    @AppStorage("lyricsLeadMilliseconds") private var timingLead = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LaunchAtLoginSetting()
            Button("Listen Together…") { openWindow(id: "listen-together") }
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
            Toggle("Spotify cover artwork", isOn: $player.upgradesSpotifyArtwork)
            Text("Loads 640 × 640 covers with Automation access to Spotify or Chrome.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 470)
    }
}


private struct LaunchAtLoginSetting: View {
    @State private var status = SMAppService.mainApp.status
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Launch at login", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: setEnabled
            ))
            if status == .requiresApproval {
                Text("Allow UnchartedOS in Login Items to finish enabling automatic startup.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Login Items…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        }
        .onAppear { refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshStatus()
        }
        .alert("Couldn’t change Launch at login", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func refreshStatus() {
        status = SMAppService.mainApp.status
    }

    private func setEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        defer { refreshStatus() }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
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
