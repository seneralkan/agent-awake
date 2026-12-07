import AppKit
import Observation
import SwiftUI

/// Menu bar item + a borderless panel that always matches the SwiftUI content's size.
///
/// Replaces `MenuBarExtra(.window)`, whose window doesn't shrink when content disappears
/// (e.g. the setup card after setup), leaving an empty translucent frame around the panel.
@MainActor
final class StatusController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let host: NSHostingController<PanelView>
    private let panel: Panel
    private let guardian: SleepGuard
    private let model: NotchModel
    private let notch: NotchSettings
    private var outsideClickMonitor: Any?
    private var sizeObservation: NSKeyValueObservation?
    /// Keeps the strips and durations current while the panel is open.
    private var minuteTimer: Timer?

    init(guardian: SleepGuard, model: NotchModel, notch: NotchSettings) {
        self.guardian = guardian
        self.model = model
        self.notch = notch
        host = NSHostingController(rootView: PanelView(guardian: guardian, model: model, notch: notch))
        host.sizingOptions = [.preferredContentSize]
        panel = Panel(contentViewController: host)
        super.init()

        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
        }
        trackIcon()
        sizeObservation = host.observe(\.preferredContentSize) { [weak self] _, _ in
            Task { @MainActor in self?.reposition() }
        }
    }

    /// The crescent with `>_` while sleep is blocked.
    private func trackIcon() {
        let awake = withObservationTracking { guardian.sleepDisabled } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.trackIcon() } }
        }
        let image = awake ? MenuBarIcon.awake : MenuBarIcon.idle
        if item.button?.image !== image { item.button?.image = image }
    }

    @objc private func toggle() {
        panel.isVisible ? close() : show()
    }

    /// Opens the panel (also from the notch's `Settings` button).
    func show() {
        guard !panel.isVisible else { return }
        model.now = Date()
        if let screen = item.button?.window?.screen ?? NSScreen.main {
            let maxHeight = floor(screen.visibleFrame.height - 12)
            if host.rootView.maxHeight != maxHeight {
                host.rootView = PanelView(guardian: guardian, model: model, notch: notch, maxHeight: maxHeight)
            }
        }
        reposition()
        panel.makeKeyAndOrderFront(nil)
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        minuteTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.now = Date() }
        }
        minuteTimer?.tolerance = 1
    }

    private func close() {
        panel.orderOut(nil)
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        outsideClickMonitor = nil
        minuteTimer?.invalidate()
        minuteTimer = nil
    }

    /// Sizes the panel to its content and hangs it under the menu bar icon, kept on screen.
    private func reposition() {
        guard let buttonWindow = item.button?.window, let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let size = host.view.fittingSize
        let anchor = buttonWindow.frame
        let visible = screen.visibleFrame
        var x = anchor.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let y = anchor.minY - size.height - 6
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
    }
}

/// Borderless, transparent panel that can still take keyboard focus (for the language menu and ⌘Q).
private final class Panel: NSPanel {
    init(contentViewController: NSViewController) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.contentViewController = contentViewController
        isFloatingPanel = true
        // Above the notch window (`.statusBar + 1`). That window keeps its expanded size while collapsed and, with
        // the menu bar icon next to the notch, covers the start of this panel. Below it, clicks on the card headers
        // there could land in the notch instead.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
}
