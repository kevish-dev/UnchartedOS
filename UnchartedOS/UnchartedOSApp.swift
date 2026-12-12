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
    @AppStorage("atollGlassVariant") private var glassVariant: LiquidGlassVariant = .defaultVariant
    @AppStorage(LyricsEffect.preference) private var lyricsEffect: LyricsEffect = .stack

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Show music on the lock screen", isOn: $player.isEnabled)
            Toggle("Keep display awake on the lock screen", isOn: $player.keepsDisplayAwake)
                .disabled(!player.isEnabled)
            Text("Keeps the display on while the music player is visible.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Player glass variant", selection: $glassVariant) {
                ForEach(LiquidGlassVariant.allCases) { variant in
                    Text("Variant \(variant.rawValue)").tag(variant)
                }
            }
            Picker("Lyrics effect", selection: $lyricsEffect) {
                ForEach(LyricsEffect.allCases, id: \.self) { effect in
                    Text(effect.rawValue).tag(effect)
                }
            }
            Toggle("High-resolution Spotify artwork", isOn: $player.upgradesSpotifyArtwork)
            Text("Uses Spotify Automation permission to find the current cover.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }
}
