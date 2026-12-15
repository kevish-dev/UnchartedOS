import AppKit
import SwiftUI

@main
struct UnchartedOSApp: App {
    @NSApplicationDelegateAdaptor(LockScreenController.self) private var player

    var body: some Scene {
        MenuBarExtra {
            ListeningMenuBarPanel(player: player)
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
    @ObservedObject var player: LockScreenController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Listen Together")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    DesktopPlayerPlacementPicker(selection: $player.desktopPlayerPlacement)
                    Button("Bring Mini Player Forward", action: player.bringDesktopPlayerForward)
                        .disabled(player.desktopPlayerPlacement == .desktop)
                } label: {
                    Label("Mini Player Placement", systemImage: "macwindow.on.rectangle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Mini player placement")
                .disabled(!player.showsDesktopPlayer)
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
            ListeningSettings(session: player.listeningSession)
                .padding(14)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
        .padding(16)
        .frame(width: 348)
    }
}
