import AppKit
import SwiftUI

/// The desktop widget's window (Phase 6): a borderless panel one level above the desktop icons, so normal windows
/// cover it the way they cover system widgets. On every Space, still in Mission Control and Show Desktop. Drag it
/// anywhere (it snaps to an 8pt grid and stays inside the visible frame); the spot is remembered per display.
/// Right-click (or Control-click) for size, Settings and Hide.
@MainActor
final class DesktopWidgetWindow: NSObject {
    let surface = NotchSurface(mode: .expanded, shown: true)
    private(set) var size: DesktopWidgetSize
    private(set) var display: UInt32
    private var screen: ScreenInfo
    private let model: NotchModel
    private let settings: NotchSettings
    private let panel = DesktopPanel()
    private var occlusion: NSObjectProtocol?
    /// Occlusion changed (the minute timer only runs while some surface is visible).
    var onVisibilityChange: () -> Void = {}

    init(size: DesktopWidgetSize, screen: NSScreen, model: NotchModel, settings: NotchSettings) {
        self.size = size
        self.display = screen.displayID
        self.screen = ScreenInfo(screen)
        self.model = model
        self.settings = settings
        super.init()
        let host = DesktopHostingView(rootView: root)
        host.onHover = { [weak self] point in self?.hover(point) }
        panel.contentView = host
        panel.onDrag = { [weak self] delta in self?.drag(by: delta) }
        panel.onDragEnd = { [weak self] in self?.dragEnded() }
        panel.onMenu = { [weak self] event in self?.showMenu(event) }
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                           object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onVisibilityChange() }
        }
        place()
        panel.orderFrontRegardless()
    }

    func close() {
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        panel.orderOut(nil)
    }

    /// On screen and not fully covered by other windows.
    var isVisible: Bool { panel.isVisible && panel.occlusionState.contains(.visible) }

    /// For tests.
    var window: NSPanel { panel }

    /// A new size or screen (settings, display arrangement). Cheap when nothing changed.
    func configure(size: DesktopWidgetSize, screen: NSScreen) {
        let info = ScreenInfo(screen)
        guard size != self.size || screen.displayID != display || info != self.screen else { return }
        let resized = size != self.size
        self.size = size
        self.display = screen.displayID
        self.screen = info
        if resized, let host = panel.contentView as? DesktopHostingView<AnyView> { host.rootView = root }
        place()
    }

    /// Large grows and shrinks with the sessions, keeping its top-left where it is.
    func relayout() {
        if panel.frame.size != contentSize { place() }
    }

    private var root: AnyView {
        AnyView(DesktopWidgetView(model: model, surface: surface, size: size))
    }

    private var contentSize: CGSize {
        DesktopWidgetGeometry.size(size, rows: model.listSessions.count, usageBlocks: model.usageBlocks)
    }

    private func place() {
        let geometry = DesktopWidgetGeometry(screen: screen)
        let size = contentSize
        let offset = geometry.clamp(settings.desktopOffset(display: display) ?? geometry.defaultOffset(size: size), size: size)
        panel.setFrame(geometry.frame(offset: offset, size: size), display: true)
        panel.invalidateShadow()
    }

    // MARK: Dragging

    private func drag(by delta: CGSize) {
        var origin = panel.frame.origin
        origin.x += delta.width
        origin.y += delta.height
        panel.setFrameOrigin(origin)
    }

    /// Lands on the screen under the widget's center, snapped and clamped there, and remembers the spot.
    private func dragEnded() {
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let target = NSScreen.screens.first { $0.frame.contains(center) }
        if let target {
            display = target.displayID
            screen = ScreenInfo(target)
        }
        let geometry = DesktopWidgetGeometry(screen: screen)
        let offset = geometry.snapped(geometry.offset(of: panel.frame), size: panel.frame.size)
        settings.setDesktopOffset(offset, display: display)
        settings.desktopDisplay = display
        panel.setFrame(geometry.frame(offset: offset, size: panel.frame.size), display: true)
    }

    // MARK: Menu

    private func showMenu(_ event: NSEvent) {
        let lang = model.language
        let menu = NSMenu()
        let names: [(DesktopWidgetSize, L10nKey)] = [(.small, .widgetSmall), (.medium, .widgetMedium), (.large, .widgetLarge)]
        for (value, key) in names {
            let item = ClosureMenuItem(title: lang.t(key)) { [weak self] in self?.settings.desktopWidget = value }
            item.state = value == size ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: lang.t(.settingsButton) + "…") { [weak self] in self?.model.onOpenSettings() })
        menu.addItem(ClosureMenuItem(title: lang.t(.hideWidget)) { [weak self] in self?.settings.desktopWidget = nil })
        if let view = panel.contentView { NSMenu.popUpContextMenu(menu, with: event, for: view) }
    }

    // MARK: Hover

    /// Row and week-cell hover from the fixed layout, like the notch (`point` is y-down in the widget; nil: outside).
    private func hover(_ point: CGPoint?) {
        var row: Int?
        var hour: NotchSurface.WeekHover?
        if let point, size != .small {
            let width = panel.frame.width
            let count = min(model.listSessions.count, size == .medium ? DesktopWidgetView.mediumRowCap : NotchLayout.expandedRowCap)
            let rowsTop: CGFloat = size == .medium ? 40 : NotchLayout.labelHeight + 4
            if point.x >= 8, point.x <= width - 8, point.y >= rowsTop {
                let index = Int((point.y - rowsTop) / NotchLayout.rowHeight)
                if index < count { row = index }
            }
            if size == .large {
                let rtl = model.language.layoutDirection == .rightToLeft
                let gridWidth = GridMetrics.week.width(columns: 24)
                let gridTop = rowsTop + CGFloat(max(count, 1)) * NotchLayout.rowHeight + 8 + NotchLayout.labelHeight + 12 + 16 + 4
                let gridStart = rtl ? width - 16 - 12 - 44 - gridWidth : 16 + 12 + 44
                let dx = point.x - gridStart, dy = point.y - gridTop
                if dx >= 0, dy >= 0, dx < gridWidth, dy < GridMetrics.week.height(rows: 7) {
                    let column = Int(dx / GridMetrics.week.pitch)
                    hour = NotchSurface.WeekHover(day: Int(dy / GridMetrics.week.pitch), hour: rtl ? 23 - column : column)
                }
            }
        }
        if surface.hoveredRow != row { surface.hoveredRow = row }
        if surface.hoveredHour != hour { surface.hoveredHour = hour }
    }
}

// MARK: - Panel

/// Borderless, never key (the widget has no keyboard use), takes the first click from any app. A press that moves
/// more than 3pt drags the widget; otherwise the press and release go to SwiftUI as a click.
final class DesktopPanel: NSPanel {
    var onDrag: (CGSize) -> Void = { _ in }
    var onDragEnd: () -> Void = {}
    var onMenu: (NSEvent) -> Void = { _ in }
    private var pressed: NSEvent?
    private var last: CGPoint?
    private var dragged = false

    /// Just above the Finder's desktop icons, under every normal window.
    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = Self.desktopLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control):
            onMenu(event)
        case .rightMouseDown:
            onMenu(event)
        case .leftMouseDown:
            pressed = event
            last = convertPoint(toScreen: event.locationInWindow)
            dragged = false
        case .leftMouseDragged where pressed != nil:
            guard let start = last else { return }
            let now = convertPoint(toScreen: event.locationInWindow)
            let delta = CGSize(width: now.x - start.x, height: now.y - start.y)
            if dragged || abs(delta.width) + abs(delta.height) > 3 {
                dragged = true
                onDrag(delta)
                last = now
            }
        case .leftMouseUp where pressed != nil:
            if dragged {
                onDragEnd()
            } else if let pressed {
                super.sendEvent(pressed)
                super.sendEvent(event)
            }
            pressed = nil
            last = nil
            dragged = false
        default:
            super.sendEvent(event)
        }
    }
}

/// Takes the first click while another app is active, and reports the pointer inside it (y down) for row hover.
final class DesktopHostingView<Content: View>: NSHostingView<Content> {
    var onHover: (CGPoint?) -> Void = { _ in }
    private var area: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        onHover(CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover(nil)
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}
