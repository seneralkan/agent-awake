import AppKit
import Testing
@testable import AgentAwake

/// The notch's event monitors run on every click in the app while it is shown. They must pass clicks through to the
/// other windows (the menu bar panel) untouched.
@MainActor
@Suite struct NotchEventTests {
    /// Records the mouse-up it receives.
    private final class Probe: NSView {
        var mouseUps = 0
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { mouseUps += 1 }
    }

    @Test func aClickElsewhereReachesItsWindowWhileTheNotchIsShown() throws {
        _ = NSApplication.shared
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeEvents-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let (_, model, settings) = PanelPreview.make(home: home, isStatic: false)
        settings.noNotchMode = .pill
        let notch = NotchController(model: model, settings: settings)
        notch.frozenClock = true
        notch.start()
        defer { settings.showInNotch = false; notch.reconcileScreens() }
        // No screen (headless runner): no notch window, no monitors, nothing to check.
        try #require(!NSScreen.screens.isEmpty)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let probe = Probe(frame: window.contentLayoutRect)
        window.contentView = probe
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 40, y: 40), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.sendEvent(event)
        }
        #expect(probe.mouseUps == 1)
    }
}
