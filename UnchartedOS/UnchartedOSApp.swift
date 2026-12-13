import AppKit
import SwiftUI

@main
struct UnchartedOSApp: App {
    @NSApplicationDelegateAdaptor(LockScreenController.self) private var player

    var body: some Scene {
        MenuBarExtra {
            ListeningMenuBarPanel(session: player.listeningSession)
        } label: {
            ListeningMenuBarIcon(session: player.listeningSession)
        }
        .menuBarExtraStyle(.window)

        Settings {
            PlayerSettings(player: player)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 740, height: 540)
    }
}

private struct ListeningMenuBarIcon: View {
    @ObservedObject var session: ListeningSession

    var body: some View {
        Image(systemName: session.mode == .idle ? "music.note" : "hifispeaker.2.fill")
            .accessibilityLabel("UnchartedOS")
    }
}

private struct ListeningMenuBarPanel: View {
    let session: ListeningSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Listen Together")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .keyboardShortcut(",")
                .help("Settings")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("Quit UnchartedOS", systemImage: "power")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .keyboardShortcut("q")
                .help("Quit UnchartedOS")
            }
            ListeningSettings(session: session)
                .padding(14)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
        .padding(16)
        .frame(width: 348)
    }
}
