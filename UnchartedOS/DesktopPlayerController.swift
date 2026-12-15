import AppKit
import CoreGraphics
import SwiftUI

enum DesktopPlayerPlacement: String, CaseIterable, Identifiable {
    case desktop, window, floating

    var id: Self { self }

    var title: String {
        switch self {
        case .desktop: "On Desktop"
        case .window: "Regular Window"
        case .floating: "Always on Top"
        }
    }

    var windowLevel: NSWindow.Level {
        switch self {
        case .desktop: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .window: .normal
        case .floating: .floating
        }
    }
}

@MainActor
final class DesktopPlayerController {
    private static let positionPreference = "desktopPlayerPosition"
    private var compactOrigin = UserDefaults.standard.string(forKey: positionPreference).map(NSPointFromString)
    private let manager: PlaybackManager
    private let lyricsService: LyricsService
    private var panel: DesktopPlayerPanel?

    init(manager: PlaybackManager, lyricsService: LyricsService) {
        self.manager = manager
        self.lyricsService = lyricsService
    }

    func update(isVisible: Bool, placement: DesktopPlayerPlacement) {
        let screens = NSScreen.screens
        guard isVisible, let mainScreen = screens.first else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        panel?.placement = placement
        guard panel?.isDragging != true else { return }

        let preferredScreen = compactOrigin.flatMap { origin in screens.first { $0.frame.contains(origin) } }
        show(on: preferredScreen ?? mainScreen, origin: preferredScreen == nil ? nil : compactOrigin,
             placement: placement)
    }

    func bringForward() {
        panel?.orderFrontRegardless()
    }

    private func finishDrag(at pointer: CGPoint) {
        guard let panel, let destination = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel.screen
        else { return }

        show(on: destination, origin: panel.frame.origin, placement: panel.placement)
        compactOrigin = panel.frame.origin
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.positionPreference)
    }

    private func show(on screen: NSScreen, origin: CGPoint?, placement: DesktopPlayerPlacement) {
        let layout = PlayerLayout(screen: screen.frame, desktopVisibleFrame: screen.visibleFrame,
                                  desktopCompactOrigin: origin)
        let panel = self.panel ?? DesktopPlayerPanel(layout: layout, screenFrame: screen.frame,
                                                     placement: placement,
                                                     onDragEnd: { [weak self] pointer in self?.finishDrag(at: pointer) })
        self.panel = panel
        if panel.layout != layout || !(panel.contentView is DesktopPlayerHostingView) {
            panel.layout = layout
            panel.screenFrame = screen.frame
            let view = NowPlayingPlayer(manager: manager, layout: layout, lyricsService: lyricsService,
                                        resize: { [weak panel] expanded, _ in panel?.setExpanded(expanded) })
            if let host = panel.contentView as? DesktopPlayerHostingView {
                host.rootView = view
            } else {
                let host = DesktopPlayerHostingView(rootView: view)
                host.sizingOptions = []
                panel.contentView = host
            }
        }
        panel.position()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private final class DesktopPlayerPanel: NSPanel {
    var placement: DesktopPlayerPlacement {
        didSet {
            guard oldValue != placement, !expanded else { return }
            level = placement.windowLevel
            if isVisible { orderFrontRegardless() }
        }
    }

    var layout: PlayerLayout
    var screenFrame: CGRect
    private var expanded = false
    private(set) var isDragging = false
    private let onDragEnd: (CGPoint) -> Void

    init(layout: PlayerLayout, screenFrame: CGRect, placement: DesktopPlayerPlacement,
         onDragEnd: @escaping (CGPoint) -> Void) {
        self.layout = layout
        self.screenFrame = screenFrame
        self.placement = placement
        self.onDragEnd = onDragEnd
        super.init(contentRect: layout.frame(in: screenFrame, expanded: false),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("desktopMiniPlayer")
        title = "UnchartedOS Desktop Player"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        level = placement.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    }

    override var canBecomeKey: Bool { expanded }

    override func sendEvent(_ event: NSEvent) {
        if placement == .window, !expanded, event.type == .leftMouseDown {
            orderFrontRegardless()
        }
        super.sendEvent(event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func position() {
        let target = layout.frame(in: screenFrame, expanded: expanded)
        if frame != target { setFrame(target, display: true) }
    }

    func drag(to origin: CGPoint) {
        guard !expanded else { return }
        isDragging = true
        setFrameOrigin(origin)
    }

    func finishDrag(at pointer: CGPoint) {
        guard isDragging else { return }
        isDragging = false
        onDragEnd(pointer)
    }

    func setExpanded(_ expanded: Bool) {
        guard self.expanded != expanded, !isDragging else { return }
        self.expanded = expanded
        position()
        contentView?.layoutSubtreeIfNeeded()

        if expanded {
            level = .popUpMenu
            makeKeyAndOrderFront(nil)
        } else {
            if isKeyWindow { orderOut(nil) }
            level = placement.windowLevel
            orderFrontRegardless()
        }
    }
}

private final class DesktopPlayerHostingView: NSHostingView<NowPlayingPlayer> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct DesktopPlayerDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        private var grabOffset: CGPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            grabOffset = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let grabOffset, let panel = window as? DesktopPlayerPanel else { return }
            let pointer = NSEvent.mouseLocation
            panel.drag(to: CGPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y))
        }

        override func mouseUp(with event: NSEvent) {
            grabOffset = nil
            (window as? DesktopPlayerPanel)?.finishDrag(at: NSEvent.mouseLocation)
        }
    }
}
