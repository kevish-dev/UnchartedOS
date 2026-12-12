import AppKit
import Combine
import IOKit.pwr_mgt
import SkyLightWindow
import SwiftUI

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
            setDisplayAwake(keepsDisplayAwake && panel != nil)
        }
    }

    @Published var upgradesSpotifyArtwork = UserDefaults.standard.bool(forKey: "upgradesSpotifyArtwork") {
        didSet {
            UserDefaults.standard.set(upgradesSpotifyArtwork, forKey: "upgradesSpotifyArtwork")
            manager.upgradesSpotifyArtwork = upgradesSpotifyArtwork
        }
    }

    private let manager = PlaybackManager()
    private let lyricsService = LyricsService()
    private var displaySleepAssertion: IOPMAssertionID?
    private var panel: NSPanel?
    private var backdrop: NSPanel?
    private var backdropTransition = 0
    private var expandedPanel = false
    private var lyricsPanel = false
    private var currentLayout: PlayerLayout?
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

    @objc private func updatePanel() {
        guard isLocked, isEnabled, hasTrack, let screen = NSScreen.screens.first else {
            setDisplayAwake(false)
            panel?.orderOut(nil)
            panel = nil
            backdrop?.orderOut(nil)
            backdrop = nil
            currentLayout = nil
            expandedPanel = false
            lyricsPanel = false
            return
        }

        let layout = PlayerLayout(screen: screen.frame)
        let window = panel ?? makePanel(frame: layout.frame(in: screen.frame, expanded: false))
        panel = window
        if layout != currentLayout {
            currentLayout = layout
            let view = LockScreenPlayer(manager: manager, layout: layout, lyricsService: lyricsService,
                                        resize: { [weak self, weak window] expanded, lyrics in
                guard let self, let window, window === self.panel, let screen = NSScreen.screens.first else { return }
                self.expandedPanel = expanded
                self.lyricsPanel = lyrics
                window.setFrame(layout.frame(in: screen.frame, expanded: expanded, lyrics: lyrics), display: true)
                window.contentView?.layoutSubtreeIfNeeded()
            }, setBackdrop: { [weak self] visible in
                self?.setBackdrop(visible)
            })
            if let host = window.contentView as? NSHostingView<LockScreenPlayer> {
                host.rootView = view
            } else {
                let host = NSHostingView(rootView: view)
                host.sizingOptions = []
                window.contentView = host
            }
        }
        backdrop?.setFrame(screen.frame, display: true)
        window.setFrame(layout.frame(in: screen.frame, expanded: expandedPanel, lyrics: lyricsPanel), display: true)
        window.orderFrontRegardless()
        setDisplayAwake(keepsDisplayAwake)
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

    private func setBackdrop(_ visible: Bool) {
        guard let player = panel, let screen = NSScreen.screens.first else { return }
        backdropTransition += 1
        let transition = backdropTransition

        if visible && backdrop == nil {
            let window = makePanel(frame: screen.frame)
            window.level = .init(rawValue: player.level.rawValue - 1)
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.alphaValue = 0
            let host = NSHostingView(rootView: AlbumArtworkBackdrop(manager: manager))
            host.sizingOptions = []
            window.contentView = host
            backdrop = window
            window.orderFrontRegardless()
        }

        guard let window = backdrop else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : 0.32
            window.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            guard !visible, let self else { return }
            Task { @MainActor [weak self] in
                guard let self, transition == self.backdropTransition else { return }
                self.backdrop?.orderOut(nil)
                self.backdrop = nil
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
        SkyLightOperator.shared.delegateWindow(window)
        return window
    }
}

private final class LockScreenPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
