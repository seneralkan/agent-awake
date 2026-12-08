import AppKit
import Observation
import SwiftUI

/// Owns the notch window (on the screen with a notch) and the pill window (on a screen without one), the minute
/// timer and the live-activity queue (design.md §5, §7, §9).
///
/// Idle costs nothing: with no active session there is no window on screen, no timer and no mouse monitor.
@MainActor
final class NotchController {
    let model: NotchModel
    let settings: NotchSettings
    /// `--demo-notch`: the clock stays at the preview's time.
    var frozenClock = false

    private var windows: [String: NotchWindow] = [:]
    /// The desktop widget (Phase 6), while the setting is on. Shares the model, the minute timer and the pauses.
    private var desktop: DesktopWidgetWindow?
    private var queue = LiveActivityQueue()
    private var transitions = SessionTransitions()
    private var minuteTimer: Timer?
    private var liveTimer: Timer?
    private var doneTimer: Timer?
    private var paused: Set<String> = []
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var started = false

    init(model: NotchModel, settings: NotchSettings) {
        self.model = model
        self.settings = settings
    }

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observe(center, NSApplication.didChangeScreenParametersNotification) { $0.reconcileScreens() }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.reconcileScreens() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.reconcileScreens() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.setPaused(true, reason: "display") }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.setPaused(false, reason: "display") }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.setPaused(true, reason: "lock") }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.setPaused(false, reason: "lock") }
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { controller in
            controller.model.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            controller.model.increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        }
        reconcileScreens()
        track()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping (NotchController) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                body(self)
            }
        }
        tokens.append((center, token))
    }

    /// Re-runs `update()` whenever the sessions, settings or usage change.
    private func track() {
        withObservationTracking {
            _ = model.monitor.notchSessions
            _ = settings.showInNotch
            _ = settings.noNotchMode
            _ = settings.desktopWidget
            _ = model.usage?.snapshots
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reconcileScreens()
                    self.track()
                }
            }
        }
        update()
    }

    // MARK: Screens

    /// One notch window per screen with a notch; one pill on the active menu bar's screen if it has no notch and the
    /// setting is `Pill`. Recomputed when screens change (lid closed, display added).
    func reconcileScreens() {
        var wanted: [String: NotchWindow.Kind] = [:]
        if settings.showInNotch {
            for screen in NSScreen.screens {
                if let geometry = NotchGeometry(screen: ScreenInfo(screen)) {
                    wanted["notch:\(screen.displayID)"] = .notch(geometry)
                }
            }
            if settings.noNotchMode == .pill, let main = NSScreen.main, !ScreenInfo(main).hasNotch {
                wanted["pill:\(main.displayID)"] = .pill(PillGeometry(screen: ScreenInfo(main)), display: main.displayID)
            }
        }
        for (key, window) in windows where wanted[key] == nil {
            window.close()
            windows[key] = nil
        }
        for (key, kind) in wanted {
            if let window = windows[key] {
                window.kind = kind
            } else {
                windows[key] = NotchWindow(kind: kind, model: model, settings: settings, controller: self)
            }
        }
        reconcileDesktop()
        update()
    }

    /// The desktop widget on its remembered display, else the main screen (the one with the menu bar).
    private func reconcileDesktop() {
        guard let size = settings.desktopWidget,
              let screen = NSScreen.screens.first(where: { $0.displayID == settings.desktopDisplay }) ?? NSScreen.screens.first
        else {
            desktop?.close()
            desktop = nil
            return
        }
        if let desktop {
            desktop.configure(size: size, screen: screen)
        } else {
            let widget = DesktopWidgetWindow(size: size, screen: screen, model: model, settings: settings)
            widget.onVisibilityChange = { [weak self] in self?.update() }
            desktop = widget
        }
    }

    /// For tests: the desktop widget's window, if the setting is on.
    var desktopWindow: NSPanel? { desktop?.window }

    // MARK: Updates

    private func update() {
        if !frozenClock { model.now = Date() }
        let sessions = model.monitor.notchSessions
        for activity in transitions.diff(sessions, now: model.now) { push(activity) }
        let visible = !NotchRows.visible(sessions, now: model.now).isEmpty
        let shown = settings.showInNotch && (visible || model.live != nil)
        for window in windows.values { window.setShown(shown) }
        desktop?.relayout()
        scheduleDoneExpiry(sessions)
        scheduleMinute()
    }

    /// Re-evaluates when a done row's 3 s in the collapsed grid are over.
    private func scheduleDoneExpiry(_ sessions: [AgentSession]) {
        doneTimer?.invalidate()
        doneTimer = nil
        guard !frozenClock, let at = NotchRows.nextDoneExpiry(sessions, now: model.now) else { return }
        doneTimer = Timer.scheduledTimer(withTimeInterval: max(at.timeIntervalSinceNow, 0) + 0.02, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    /// One wall-clock-aligned timer for every grid (tolerance 1 s), only while something is shown and drawing.
    private func scheduleMinute() {
        let anyShown = windows.values.contains { $0.surface.shown } || desktop?.isVisible == true
        guard anyShown, paused.isEmpty, !frozenClock else {
            minuteTimer?.invalidate()
            minuteTimer = nil
            return
        }
        guard minuteTimer == nil else { return }
        let next = Date(timeIntervalSince1970: (floor(Date().timeIntervalSince1970 / 60) + 1) * 60 + 0.05)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.minuteTimer = nil
                self.update()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    /// Display asleep or screen locked: no animations, no minute timer. Counting continues in the data layer. On
    /// wake, the current values are drawn without animation.
    private func setPaused(_ on: Bool, reason: String) {
        if on { paused.insert(reason) } else { paused.remove(reason) }
        model.animationsEnabled = paused.isEmpty && !model.isStatic
        if paused.isEmpty {
            model.animationsEnabled = false
            update()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.model.animationsEnabled = true }
            }
        } else {
            minuteTimer?.invalidate()
            minuteTimer = nil
        }
    }

    // MARK: Live activities

    /// Queues an event moment (needs you, usage threshold, failed, finished).
    func push(_ activity: LiveActivity) {
        let open = windows.values.contains { $0.surface.mode != .collapsed }
        let fullScreen = windows.values.contains { $0.isOnFullScreenSpace }
        if queue.push(activity, now: Date(), open: open, fullScreen: fullScreen) { applyLive() }
    }

    func clearLive() {
        guard queue.current != nil || model.live != nil else { return }
        queue.clear()
        liveTimer?.invalidate()
        model.live = nil
    }

    private func applyLive() {
        let next = queue.current
        if next?.at != model.live?.at || next == nil {
            withAnimation(model.reduceMotion ? .linear(duration: Motion.feedback) : Motion.ease(next == nil ? Motion.close : Motion.expand)) {
                model.live = next
            }
            if let next, next.kind.announces { announce(next) }
        } else {
            model.live = next
        }
        liveTimer?.invalidate()
        if let until = queue.currentUntil {
            liveTimer = Timer.scheduledTimer(withTimeInterval: max(until.timeIntervalSinceNow, 0.05), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.queue.advance(now: Date()) { self.applyLive() }
                    self.update()
                }
            }
        }
        update()
    }

    private func announce(_ activity: LiveActivity) {
        let lines = activity.lines(model.language, now: model.now)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(lines.title), \(lines.detail)",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Closes peek and Expanded on every window (the panel is opening).
    func collapseAll() {
        for window in windows.values { window.collapse() }
    }

    // MARK: Demo

    /// `--demo-notch <state>`: forces a state on every window (for checking the real notch).
    func force(mode: NotchSurface.Mode, live: LiveActivity?) {
        for window in windows.values {
            window.surface.mode = mode
        }
        if let live {
            queue.clear()
            model.live = live
        }
        update()
    }
}

// MARK: - One window

/// A notch or pill window: borderless, non-activating, one level above status items, on every Space and over
/// full-screen apps. Clicks pass through everywhere outside the visible shape.
@MainActor
final class NotchWindow: NSObject {
    enum Kind: Equatable {
        case notch(NotchGeometry)
        case pill(PillGeometry, display: UInt32)
    }

    var kind: Kind {
        didSet { if kind != oldValue { place() } }
    }
    let surface = NotchSurface()
    private let model: NotchModel
    private let settings: NotchSettings
    private weak var controller: NotchController?
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var hoverTimer: Timer?
    private var closeTimer: Timer?
    private var hideWork: DispatchWorkItem?

    init(kind: Kind, model: NotchModel, settings: NotchSettings, controller: NotchController) {
        self.kind = kind
        self.model = model
        self.settings = settings
        self.controller = controller
        panel = NotchPanel()
        super.init()
        let root: AnyView
        switch kind {
        case .notch(let geometry):
            root = AnyView(NotchRootView(model: model, surface: surface, notchWidth: geometry.notchWidth,
                                         notchHeight: geometry.notchHeight, centerX: geometry.centerX))
        case .pill:
            root = AnyView(PillRootView(model: model, surface: surface))
        }
        panel.contentView = FirstMouseHostingView(rootView: root)
        panel.onPillDrag = { [weak self] delta, ended in self?.dragPill(by: delta, ended: ended) }
        panel.onPillDoubleClick = { [weak self] in self?.resetPill() }
        panel.onPillClick = { [weak self] in
            guard let self else { return }
            NotchActions.tapBand(self.surface)
            self.modeChanged()
        }
        panel.isPill = { [weak self] point in self?.pillRect(windowPoint: point) ?? false }
        place()
    }

    func close() {
        removeMonitors()
        panel.orderOut(nil)
    }

    var isOnFullScreenSpace: Bool {
        guard let screen = panel.screen ?? NSScreen.main else { return false }
        return FullScreenCheck.isFullScreen(screen)
    }

    private func place() {
        switch kind {
        case .notch(let geometry):
            panel.setFrame(geometry.windowFrame, display: false)
            if let host = panel.contentView as? FirstMouseHostingView<AnyView> {
                host.rootView = AnyView(NotchRootView(model: model, surface: surface, notchWidth: geometry.notchWidth,
                                                      notchHeight: geometry.notchHeight, centerX: geometry.centerX))
            }
        case .pill(let geometry, let display):
            let offset = geometry.clamp(settings.pillOffset(display: display), pillWidth: pillWidth)
            panel.setFrame(geometry.windowFrame(offset: offset), display: false)
        }
    }

    // MARK: Showing

    func setShown(_ shown: Bool) {
        guard shown != surface.shown else { return }
        hideWork?.cancel()
        if shown {
            panel.orderFrontRegardless()
            installMonitors()
            if model.isStatic || !model.animationsEnabled {
                surface.shown = true
            } else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        withAnimation(self.shapeAnimation(Motion.peek)) { self.surface.shown = true }
                    }
                }
            }
        } else {
            withAnimation(shapeAnimation(Motion.close)) {
                surface.shown = false
                surface.mode = .collapsed
            }
            panel.ignoresMouseEvents = true
            removeMonitors()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.surface.shown else { return }
                    self.panel.orderOut(nil)
                }
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.close + 0.06, execute: work)
        }
    }

    private func shapeAnimation(_ seconds: Double) -> Animation? {
        guard model.animationsEnabled else { return nil }
        return model.reduceMotion ? .linear(duration: Motion.feedback) : Motion.ease(seconds)
    }

    func collapse() { setMode(.collapsed) }

    private func setMode(_ mode: NotchSurface.Mode) {
        guard surface.mode != mode else { return }
        let duration = mode == .expanded ? Motion.expand : mode == .peek ? Motion.peek : Motion.close
        if mode != .collapsed { controller?.clearLive() }
        withAnimation(shapeAnimation(duration)) { surface.mode = mode }
        modeChanged()
    }

    /// Expanded takes key focus (Esc, arrows, Return); leaving it gives the keyboard back.
    private func modeChanged() {
        if surface.mode != .collapsed { controller?.clearLive() }
        surface.hoveredRow = nil
        surface.hoveredHour = nil
        if surface.mode == .expanded {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    // MARK: Pointer

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        panel.acceptsMouseMovedEvents = true
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseUp], handler: { [weak self] event in
            // `keyCode` only on a key event: on a mouse event it raises, and AppKit then drops the click (every
            // button in the app went dead while the notch was shown).
            let isKey = event.type == .keyDown, keyCode = isKey ? event.keyCode : 0, window = event.windowNumber
            let consumed = MainActor.assumeIsolated { self?.handleLocal(isKey: isKey, keyCode: keyCode, window: window) ?? false }
            return consumed ? nil : event
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hoverTimer?.invalidate()
        closeTimer?.invalidate()
        hoverTimer = nil
        closeTimer = nil
    }

    /// Hit-tests the visible shape: mouse events are taken only inside it. Hover intent: peek after 120 ms inside the
    /// shape (plus 4pt below it), close 240 ms after leaving.
    private func pointerMoved() {
        guard surface.shown else { return }
        let point = NSEvent.mouseLocation
        let rect = visibleRect()
        let inside = rect.contains(point)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        let near = CGRect(x: rect.minX, y: rect.minY - 4, width: rect.width, height: rect.height + 4).contains(point)
        switch surface.mode {
        case .collapsed:
            if near {
                if hoverTimer == nil {
                    hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            self.hoverTimer = nil
                            let r = self.visibleRect()
                            let p = NSEvent.mouseLocation
                            if self.surface.mode == .collapsed,
                               CGRect(x: r.minX, y: r.minY - 4, width: r.width, height: r.height + 4).contains(p) {
                                self.setMode(.peek)
                            }
                        }
                    }
                }
            } else {
                hoverTimer?.invalidate()
                hoverTimer = nil
            }
        case .peek:
            if near {
                closeTimer?.invalidate()
                closeTimer = nil
            } else if closeTimer == nil {
                closeTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.closeTimer = nil
                        if self.surface.mode == .peek { self.setMode(.collapsed) }
                    }
                }
            }
        case .expanded:
            break
        }
        updateHover(point, inside: inside)
    }

    private func clickedOutside() {
        guard surface.mode == .expanded, !visibleRect().contains(NSEvent.mouseLocation) else { return }
        setMode(.collapsed)
    }

    /// Returns true when the key was handled (Esc, arrows, Return in Expanded).
    private func handleLocal(isKey: Bool, keyCode: UInt16, window: Int) -> Bool {
        if !isKey {
            // A tap inside SwiftUI may have changed the mode (band, row, `+N more`). Only a tap in this window: one in
            // the menu bar panel must not hand the keyboard to an expanded notch.
            guard window == panel.windowNumber else { return false }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.modeChanged() }
            }
            return false
        }
        guard surface.mode == .expanded, window == panel.windowNumber else { return false }
        let rows = model.listSessions
        switch keyCode {
        case 53: // Esc
            setMode(.collapsed)
        case 125: // down
            surface.hoveredRow = min((surface.hoveredRow ?? -1) + 1, rows.count - 1)
        case 126: // up
            surface.hoveredRow = max((surface.hoveredRow ?? rows.count) - 1, 0)
        case 36, 76: // Return
            if let i = surface.hoveredRow, rows.indices.contains(i) { NotchActions.focus(rows[i], model: model, surface: surface) }
            modeChanged()
        default:
            return false
        }
        return true
    }

    /// Row and week-cell hover from the deterministic layout (design.md §5), in window coordinates.
    private func updateHover(_ point: CGPoint, inside: Bool) {
        let x = point.x - panel.frame.minX, y = panel.frame.maxY - point.y
        var row: Int?
        var hour: NotchSurface.WeekHover?
        if inside, surface.mode != .collapsed {
            let (left, top) = bodyOrigin()
            let width = NotchLayout.openMinWidth
            let rtl = model.language.layoutDirection == .rightToLeft
            let count = surface.mode == .peek ? min(model.notchSessions.count, NotchLayout.peekRowCap)
                                              : min(model.listSessions.count, NotchLayout.expandedRowCap)
            let rowsTop = top + (surface.mode == .peek ? 4 : NotchLayout.labelHeight + 4)
            if x >= left + 8, x <= left + width - 8, y >= rowsTop {
                let index = Int((y - rowsTop) / NotchLayout.rowHeight)
                if index < count { row = index }
            }
            if surface.mode == .expanded {
                let gridTop = rowsTop + CGFloat(max(count, 1)) * NotchLayout.rowHeight + 8 + NotchLayout.labelHeight + 12 + 16 + 4
                let gridStart = rtl ? left + width - 16 - 12 - 44 - GridMetrics.week.width(columns: 24) : left + 16 + 12 + 44
                let dx = x - gridStart, dy = y - gridTop
                if dx >= 0, dy >= 0, dx < GridMetrics.week.width(columns: 24), dy < GridMetrics.week.height(rows: 7) {
                    let column = Int(dx / GridMetrics.week.pitch)
                    hour = NotchSurface.WeekHover(day: Int(dy / GridMetrics.week.pitch), hour: rtl ? 23 - column : column)
                }
            }
        }
        if surface.hoveredRow != row, surface.mode == .peek || row != nil || !inside { surface.hoveredRow = row }
        if surface.hoveredHour != hour { surface.hoveredHour = hour }
    }

    /// Top-left of the content under the band (window coordinates, y down).
    private func bodyOrigin() -> (CGFloat, CGFloat) {
        switch kind {
        case .notch(let geometry):
            return (geometry.centerX - geometry.openWidth / 2, geometry.notchHeight)
        case .pill:
            return ((panel.frame.width - NotchLayout.openMinWidth) / 2, NotchLayout.pillHeight + NotchLayout.pillGap)
        }
    }

    /// The visible shape in screen coordinates (where mouse events are taken).
    private func visibleRect() -> CGRect {
        switch kind {
        case .notch(let geometry):
            let dims = NotchRootView.dims(model: model, surface: surface, notchWidth: geometry.notchWidth,
                                          notchHeight: geometry.notchHeight)
            return geometry.shapeRect(width: dims.width, height: dims.height)
        case .pill:
            let frame = panel.frame
            let pill = CGRect(x: frame.midX - pillWidth / 2, y: frame.maxY - NotchLayout.pillHeight,
                              width: pillWidth, height: NotchLayout.pillHeight)
            guard surface.mode != .collapsed || model.live != nil else { return pill }
            let body: CGFloat = switch surface.mode {
            case .peek: NotchLayout.peekBody(rows: min(model.notchSessions.count, NotchLayout.peekRowCap),
                                             more: model.notchSessions.count > NotchLayout.peekRowCap)
            case .expanded: NotchLayout.expandedBody(rows: model.listSessions.count, usageBlocks: model.usageBlocks)
            case .collapsed: NotchLayout.liveBody
            }
            // The pill, the 8pt gap and the panel, as one region so moving down from the pill keeps peek open.
            let panelRect = CGRect(x: frame.midX - NotchLayout.openMinWidth / 2, y: pill.minY - NotchLayout.pillGap - body,
                                   width: NotchLayout.openMinWidth, height: body + NotchLayout.pillGap)
            return pill.union(panelRect)
        }
    }

    // MARK: Pill

    private var pillWidth: CGFloat {
        let columns = model.collapsed.columns
        let grid = GridMetrics.minute.width(columns: columns) + (model.collapsed.hidden > 0 ? 18 : 0)
        return NotchLayout.pillWidth(gridWidth: grid, usage: model.mostCritical != nil)
    }

    private func pillRect(windowPoint point: CGPoint) -> Bool {
        guard case .pill = kind else { return false }
        let frame = panel.frame
        let rect = CGRect(x: frame.width / 2 - pillWidth / 2, y: frame.height - NotchLayout.pillHeight,
                          width: pillWidth, height: NotchLayout.pillHeight)
        return rect.contains(point)
    }

    private func dragPill(by delta: CGSize, ended: Bool) {
        guard case .pill(let geometry, let display) = kind else { return }
        let current = settings.pillOffset(display: display)
        let next = geometry.clamp(CGSize(width: current.width + delta.width, height: current.height + delta.height),
                                  pillWidth: pillWidth)
        settings.setPillOffset(next, display: display)
        panel.setFrameOrigin(geometry.windowFrame(offset: next).origin)
    }

    private func resetPill() {
        guard case .pill(let geometry, let display) = kind else { return }
        settings.setPillOffset(.zero, display: display)
        panel.setFrameOrigin(geometry.windowFrame(offset: .zero).origin)
    }
}

// MARK: - Panel

final class NotchPanel: NSPanel {
    var isPill: (CGPoint) -> Bool = { _ in false }
    var onPillDrag: (CGSize, Bool) -> Void = { _, _ in }
    var onPillClick: () -> Void = {}
    var onPillDoubleClick: () -> Void = {}
    private var dragStart: CGPoint?
    private var dragged = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The pill drags (down to where Expanded still fits under it); a click toggles Expanded; a double-click re-centers it.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where isPill(event.locationInWindow):
            if event.clickCount == 2 {
                onPillDoubleClick()
                dragStart = nil
                return
            }
            dragStart = NSEvent.mouseLocation
            dragged = false
            return
        case .leftMouseDragged where dragStart != nil:
            let now = NSEvent.mouseLocation
            guard let start = dragStart else { return }
            let delta = CGSize(width: now.x - start.x, height: now.y - start.y)
            if dragged || abs(delta.width) + abs(delta.height) > 3 {
                dragged = true
                onPillDrag(delta, false)
                dragStart = now
            }
            return
        case .leftMouseUp where dragStart != nil:
            if !dragged { onPillClick() }
            dragStart = nil
            return
        default:
            super.sendEvent(event)
        }
    }
}

/// Takes the first click even though the app is not active (the notch is used from other apps).
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Screens

extension ScreenInfo {
    @MainActor
    init(_ screen: NSScreen) {
        self.init(frame: screen.frame, visibleFrame: screen.visibleFrame,
                  auxiliaryTopLeft: screen.auxiliaryTopLeftArea, auxiliaryTopRight: screen.auxiliaryTopRightArea,
                  safeAreaTop: screen.safeAreaInsets.top)
    }
}

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Whether the frontmost window on a screen is a full-screen app (window bounds only; no Screen Recording needed).
enum FullScreenCheck {
    @MainActor
    static func isFullScreen(_ screen: NSScreen) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return false }
        let own = ProcessInfo.processInfo.processIdentifier
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != own,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            return bounds.size == screen.frame.size
        }
        return false
    }
}

// MARK: - Click to focus

/// Brings a session's terminal or IDE forward (Phase 4). Best effort: any failure is ignored.
@MainActor
enum HostAppFocus {
    static let cursorBundleID = "com.todesktop.230313mzl4w4u92"

    static func focus(_ session: AgentSession) {
        let resolver = HostAppResolver(parent: parentPID, isApp: { pid in
            NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
        })
        var pid = session.pid
        if pid == nil, session.tool != "cursor" {
            pid = ProcessScanner.scan(names: [session.tool]).first?.pid
        }
        if let pid, let host = resolver.hostApp(for: pid), let app = NSRunningApplication(processIdentifier: host) {
            activate(app)
        } else if session.tool == "cursor",
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: cursorBundleID).first {
            activate(app)
        }
    }

    private static func activate(_ app: NSRunningApplication) {
        if !app.activate(), let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
    }

    /// `proc_pidinfo(PROC_PIDTBSDINFO)` → `pbi_ppid`.
    nonisolated static func parentPID(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }
}
