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

    var body: some View {
        Toggle("Show music on the lock screen", isOn: $player.isEnabled)
            .padding(24)
    }
}
