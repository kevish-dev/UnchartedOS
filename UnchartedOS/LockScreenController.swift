import AppKit
import Combine
import CoreGraphics
import IOKit.pwr_mgt
import SkyLightWindow
import SwiftUI

enum LockScreenDisplayMode: String, CaseIterable {
    case primary = "Main display"
    case all = "All connected displays"
    case selected = "Selected displays"
}

struct LockScreenDisplayChoice: Identifiable, Equatable {
    let id: String
    let title: String
}

@MainActor
final class LockScreenController: NSObject, NSApplicationDelegate, ObservableObject {
    private static let preference = "showLockScreenPlayer"
    private static let keepAwakePreference = "keepLockScreenDisplayAwake"
    @Published var isEnabled = UserDefaults.standard.object(forKey: preference) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.preference)
            updatePanel()
        }
    }

    @Published var keepsDisplayAwake = UserDefaults.standard.bool(forKey: keepAwakePreference) {
        didSet {
            UserDefaults.standard.set(keepsDisplayAwake, forKey: Self.keepAwakePreference)
            setDisplayAwake(keepsDisplayAwake && !panels.isEmpty)
        }
    }

    @Published var showsDesktopPlayer = UserDefaults.standard.object(forKey: "showDesktopPlayer") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsDesktopPlayer, forKey: "showDesktopPlayer")
            updatePanel()
        }
    }

    @Published var desktopPlayerPlacement = DesktopPlayerPlacement(
        rawValue: UserDefaults.standard.string(forKey: "desktopPlayerPlacement") ?? ""
    ) ?? .desktop {
        didSet {
            UserDefaults.standard.set(desktopPlayerPlacement.rawValue, forKey: "desktopPlayerPlacement")
            updateDesktopPlayer()
        }
    }

    func bringDesktopPlayerForward() {
        guard showsDesktopPlayer, !isLocked else { return }
        desktopPlayer.bringForward()
    }

    @Published var upgradesSpotifyArtwork = UserDefaults.standard.object(forKey: "upgradesSpotifyArtwork") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(upgradesSpotifyArtwork, forKey: "upgradesSpotifyArtwork")
            manager.upgradesSpotifyArtwork = upgradesSpotifyArtwork
        }
    }

    @Published var displayMode = LockScreenDisplayMode(
        rawValue: UserDefaults.standard.string(forKey: "lockScreenDisplayMode") ?? ""
    ) ?? .primary {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "lockScreenDisplayMode")
            if displayMode == .selected, UserDefaults.standard.object(forKey: "lockScreenDisplayIDs") == nil,
               let primary = displays.first {
                setDisplay(primary.id, selected: true)
            } else {
                updatePanel()
            }
        }
    }

    @Published private(set) var displays: [LockScreenDisplayChoice] = []
    @Published private(set) var selectedDisplayIDs = Set(UserDefaults.standard.stringArray(forKey: "lockScreenDisplayIDs") ?? [])

    func setDisplay(_ id: String, selected: Bool) {
        if selected {
            selectedDisplayIDs.insert(id)
        } else {
            selectedDisplayIDs.remove(id)
        }
        UserDefaults.standard.set(selectedDisplayIDs.sorted(), forKey: "lockScreenDisplayIDs")
        updatePanel()
    }

    private final class DisplayPanel {
        let player: NSPanel
        var screenFrame: CGRect
        var layout: PlayerLayout?
        var backdrop: NSPanel?
        var backdropTransition = 0
        var expanded = false
        var showsLyrics = false

        init(player: NSPanel, screenFrame: CGRect) {
            self.player = player
            self.screenFrame = screenFrame
        }

        func orderOut() {
            backdrop?.orderOut(nil)
            player.orderOut(nil)
        }
    }

    private let manager = PlaybackManager()
    private(set) lazy var listeningSession = ListeningSession(player: manager)
    private let lyricsService = LyricsService()
    private lazy var desktopPlayer = DesktopPlayerController(manager: manager, lyricsService: lyricsService)
    private var displaySleepAssertion: IOPMAssertionID?
    private var panels: [String: DisplayPanel] = [:]
    private var isLocked = false
    private var hasTrack = false
    private var subscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil)
        center.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updatePanel),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        isLocked = session?["CGSSessionScreenIsLocked"] as? Bool ?? false
        subscription = manager.$track.map { $0 != nil }.removeDuplicates().sink { [weak self] present in
            self?.hasTrack = present
            self?.updatePanel()
        }
        manager.upgradesSpotifyArtwork = upgradesSpotifyArtwork
        manager.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        listeningSession.leave()
        desktopPlayer.update(isVisible: false, placement: desktopPlayerPlacement)
        setDisplayAwake(false)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        manager.stop()
    }

    @objc private func didLock() {
        isLocked = true
        updatePanel()
    }

    @objc private func didUnlock() {
        isLocked = false
        updatePanel()
    }

    private func updateDesktopPlayer() {
        desktopPlayer.update(isVisible: showsDesktopPlayer && !isLocked, placement: desktopPlayerPlacement)
    }

    @objc private func updatePanel() {
        updateDesktopPlayer()
        let screens = NSScreen.screens.compactMap { screen in
            Self.displayID(for: screen).map { (id: $0, screen: screen) }
        }
        let names = Dictionary(grouping: screens, by: { $0.screen.localizedName })
        let choices = screens.enumerated().map { index, display in
            let name = display.screen.localizedName
            let title = (names[name]?.count ?? 0) > 1 ? "\(name) (\(index + 1))" : name
            return LockScreenDisplayChoice(id: display.id, title: title)
        }
        if displays != choices { displays = choices }

        let visibleScreens = screens.enumerated().filter { index, display in
            guard isLocked, isEnabled, hasTrack else { return false }
            switch displayMode {
            case .primary: return index == 0
            case .all: return true
            case .selected: return selectedDisplayIDs.contains(display.id)
            }
        }.map(\.element)
        let visibleIDs = Set(visibleScreens.map(\.id))
        for id in panels.keys.filter({ !visibleIDs.contains($0) }) {
            panels.removeValue(forKey: id)?.orderOut()
        }

        for (id, screen) in visibleScreens {
            let frame = screen.frame
            let layout = PlayerLayout(screen: frame)
            let panel = panels[id] ?? DisplayPanel(
                player: makePanel(frame: layout.frame(in: frame, expanded: false)), screenFrame: frame
            )
            panels[id] = panel
            panel.screenFrame = frame
            if layout != panel.layout {
                panel.layout = layout
                let view = NowPlayingPlayer(
                    manager: manager, layout: layout, lyricsService: lyricsService,
                    resize: { [weak self, weak panel] expanded, lyrics in
                        guard let self, let panel, self.panels[id] === panel else { return }
                        panel.expanded = expanded
                        panel.showsLyrics = lyrics
                        self.position(panel, layout: layout)
                        panel.player.contentView?.layoutSubtreeIfNeeded()
                    },
                    setBackdrop: { [weak self, weak panel] visible in
                        guard let self, let panel, self.panels[id] === panel else { return }
                        self.setBackdrop(visible, on: panel)
                    }
                )
                if let host = panel.player.contentView as? NSHostingView<NowPlayingPlayer> {
                    host.rootView = view
                } else {
                    let host = NSHostingView(rootView: view)
                    host.sizingOptions = []
                    panel.player.contentView = host
                }
            }
            panel.backdrop?.setFrame(frame, display: true)
            position(panel, layout: layout)
            panel.player.orderFrontRegardless()
        }

        setDisplayAwake(keepsDisplayAwake && !panels.isEmpty)
    }

    private static func displayID(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let display = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else {
            return String(display)
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private func position(_ panel: DisplayPanel, layout: PlayerLayout) {
        panel.player.setFrame(layout.frame(in: panel.screenFrame, expanded: panel.expanded, lyrics: panel.showsLyrics),
                              display: true)
    }

    private func setDisplayAwake(_ awake: Bool) {
        if awake {
            guard displaySleepAssertion == nil else { return }
            var assertion = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "UnchartedOS lock-screen player" as CFString,
                &assertion
            )
            if result == kIOReturnSuccess {
                displaySleepAssertion = assertion
            }
        } else if let assertion = displaySleepAssertion {
            IOPMAssertionRelease(assertion)
            displaySleepAssertion = nil
        }
    }

    private func setBackdrop(_ visible: Bool, on panel: DisplayPanel) {
        panel.backdropTransition += 1
        let transition = panel.backdropTransition

        if visible && panel.backdrop == nil {
            let window = makePanel(frame: panel.screenFrame)
            window.level = .init(rawValue: panel.player.level.rawValue - 1)
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.alphaValue = 0
            let host = NSHostingView(rootView: AlbumArtworkBackdrop(manager: manager))
            host.sizingOptions = []
            window.contentView = host
            panel.backdrop = window
            window.orderFrontRegardless()
        }

        guard let window = panel.backdrop else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : 0.32
            window.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak panel] in
            guard !visible, let panel else { return }
            Task { @MainActor [weak panel] in
                guard let panel, transition == panel.backdropTransition else { return }
                panel.backdrop?.orderOut(nil)
                panel.backdrop = nil
            }
        }
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let window = LockScreenPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.setFrame(frame, display: false)
        SkyLightOperator.shared.delegateWindow(window)
        return window
    }
}

private final class LockScreenPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
