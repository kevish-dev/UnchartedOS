import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, lockScreen, appearance, lyrics, artwork, listenTogether

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .lockScreen: "Lock Screen"
        case .appearance: "Appearance"
        case .lyrics: "Lyrics"
        case .artwork: "Artwork"
        case .listenTogether: "Listen Together"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .lockScreen: "lock"
        case .appearance: "square.on.square"
        case .lyrics: "quote.bubble"
        case .artwork: "photo"
        case .listenTogether: "hifispeaker.2"
        }
    }

    var searchTerms: [String] {
        switch self {
        case .general: ["launch at login", "startup", "version", "desktop mini player", "widget", "always on top"]
        case .lockScreen: ["show music", "keep display awake", "show player on", "selected displays", "monitor"]
        case .appearance: ["player glass variant", "liquid glass"]
        case .lyrics: ["lyrics effect", "lyrics timing", "sync", "preview"]
        case .artwork: ["spotify cover artwork", "automation", "album art"]
        case .listenTogether: ["host", "join", "nearby macs", "pairing code", "guest speaker delay", "audio"]
        }
    }
}

struct PlayerSettings: View {
    @ObservedObject var player: LockScreenController
    @AppStorage(LiquidGlassVariant.preferenceKey) private var glassVariant: LiquidGlassVariant = .defaultVariant
    @AppStorage(LyricsEffect.preference) private var lyricsEffect: LyricsEffect = .stack
    @AppStorage("lyricsLeadMilliseconds") private var timingLead = 150
    @SceneStorage("selectedSettingsPane") private var selection: SettingsSection = .general
    @State private var search = ""

    private var visibleSections: [SettingsSection] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        return SettingsSection.allCases.filter { section in
            let searchable = ([section.title] + section.searchTerms).joined(separator: " ")
            return terms.allSatisfy { searchable.localizedStandardContains(String($0)) }
        }
    }

    private var activeSection: SettingsSection? {
        visibleSections.contains(selection) ? selection : visibleSections.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            sidebar
                .frame(width: 188)

            if let section = activeSection {
                detail(section)
            } else {
                ContentUnavailableView.search(text: search)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(minWidth: 650, idealWidth: 740, minHeight: 460, idealHeight: 540)
        .controlSize(.regular)
        .toggleStyle(.switch)
        .background {
            SettingsGlass(cornerRadius: 24)
                .ignoresSafeArea()
        }
        // The window material keeps empty areas in the window’s mouse hit region.
        .containerBackground(.ultraThinMaterial, for: .window)
    }

    private var sidebar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search settings", text: $search)
                    .textFieldStyle(.plain)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background {
                SettingsGlass(cornerRadius: 10)
            }

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(visibleSections) { section in
                        SettingsSidebarRow(section: section,
                                           isSelected: section == activeSection) {
                            selection = section
                        }
                    }
                }
                .padding(3)
            }
            .scrollIndicators(.hidden)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            SettingsGlass()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings categories")
    }

    private func detail(_ section: SettingsSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(section.title, systemImage: section.symbol)
                .font(.system(size: 24, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)

            ScrollView {
                pane(section)
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
            .id(section)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func pane(_ section: SettingsSection) -> some View {
        switch section {
        case .general:
            SettingsGroup {
                LaunchAtLoginSetting()
                Divider()
                Toggle("Show desktop mini player", isOn: $player.showsDesktopPlayer)
                DesktopPlayerPlacementPicker(selection: $player.desktopPlayerPlacement)
                    .pickerStyle(.menu)
                    .disabled(!player.showsDesktopPlayer)
                Text("Drag the title area to move the mini player. Click the cover to expand or collapse it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Divider()
                    LabeledContent("Version", value: version)
                }
            }
        case .lockScreen:
            lockScreenPane
        case .appearance:
            SettingsGroup {
                Picker("Player glass variant", selection: $glassVariant) {
                    ForEach(LiquidGlassVariant.allCases) { variant in
                        Text("Variant \(variant.rawValue)").tag(variant)
                    }
                }
                .pickerStyle(.menu)
                LockScreenGlassPreview(variant: glassVariant)
            }
        case .lyrics:
            SettingsGroup {
                Picker("Lyrics effect", selection: $lyricsEffect) {
                    ForEach(LyricsEffect.allCases, id: \.self) { effect in
                        Text(effect.rawValue).tag(effect)
                    }
                }
                .pickerStyle(.menu)
                Divider()
                Stepper(value: $timingLead, in: -1000...1000, step: 50) {
                    LabeledContent("Lyrics timing", value: timingDescription)
                }
                LyricsSettingsPreview(effect: lyricsEffect)
            }
        case .artwork:
            SettingsGroup {
                Toggle("Spotify cover artwork", isOn: $player.upgradesSpotifyArtwork)
                Text("Loads 640 × 640 covers with Automation access to Spotify or Chrome.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .listenTogether:
            SettingsGroup {
                ListeningSettings(session: player.listeningSession)
            }
        }
    }

    private var lockScreenPane: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup {
                Toggle("Show music on the lock screen", isOn: $player.isEnabled)
                Divider()
                Toggle("Keep display awake", isOn: $player.keepsDisplayAwake)
                    .disabled(!player.isEnabled)
                Text("Keeps the display awake while the player is visible.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Displays")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)

                SettingsGroup {
                    Picker("Show player on", selection: $player.displayMode) {
                        ForEach(LockScreenDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)

                    if player.displayMode == .selected {
                        Divider()
                        if player.displays.isEmpty {
                            Text("No displays detected.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(player.displays) { display in
                            Toggle(display.title, isOn: Binding(
                                get: { player.selectedDisplayIDs.contains(display.id) },
                                set: { player.setDisplay(display.id, selected: $0) }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                }
            }
        }
    }

    private var timingDescription: String {
        if timingLead == 0 { return "On time" }
        return "\(abs(timingLead)) ms \(timingLead > 0 ? "earlier" : "later")"
    }
}

private struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsGlass()
        }
    }
}

private struct SettingsSidebarRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 19)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background {
                if isSelected {
                    SettingsGlass(cornerRadius: 10)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.06))
                }
            }
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
    }
}

struct DesktopPlayerPlacementPicker: View {
    @Binding var selection: DesktopPlayerPlacement

    var body: some View {
        Picker("Mini player placement", selection: $selection) {
            ForEach(DesktopPlayerPlacement.allCases) { placement in
                Text(placement.title).tag(placement)
            }
        }
    }
}
