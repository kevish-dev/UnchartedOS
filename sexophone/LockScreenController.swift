import AppKit
import Combine
import SkyLightWindow
import SwiftUI

@MainActor
final class LockScreenController: NSObject, NSApplicationDelegate, ObservableObject {
    private static let preference = "showLockScreenPlayer"
    @Published var isEnabled = UserDefaults.standard.object(forKey: preference) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.preference)
            updatePanel()
        }
    }

    private let manager = PlaybackManager()
    private var panel: NSPanel?
    private var expandedPanel = false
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
        manager.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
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
            panel?.orderOut(nil)
            panel = nil
            currentLayout = nil
            expandedPanel = false
            return
        }

        let layout = PlayerLayout(screen: screen.frame)
        let window = panel ?? makePanel(frame: layout.frame(in: screen.frame, expanded: false))
        panel = window
        if layout != currentLayout {
            currentLayout = layout
            let view = LockScreenPlayer(manager: manager, layout: layout) { [weak self, weak window] expanded in
                guard let self, let window, window === self.panel, let screen = NSScreen.screens.first else { return }
                self.expandedPanel = expanded
                window.setFrame(layout.frame(in: screen.frame, expanded: expanded), display: true)
            }
            if let host = window.contentView as? NSHostingView<LockScreenPlayer> {
                host.rootView = view
            } else {
                let host = NSHostingView(rootView: view)
                host.sizingOptions = []
                window.contentView = host
            }
        }
        window.setFrame(layout.frame(in: screen.frame, expanded: expandedPanel), display: true)
        window.orderFrontRegardless()
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        SkyLightOperator.shared.delegateWindow(window)
        return window
    }
}
