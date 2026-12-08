import AppKit
import Testing
@testable import AgentAwake

/// The desktop widget (Phase 6): placement math, the setting, the window and its clicks and drags.
@MainActor
@Suite struct DesktopWidgetTests {
    /// A 1512 × 982 MacBook screen: a 33pt menu bar, a 70pt Dock.
    private let laptop = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                    visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 879),
                                    auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0)
    private let small = CGSize(width: 176, height: 176)

    // MARK: Geometry

    @Test func sizesFollowTheFamiliesAndLargeGrowsWithTheSessions() {
        #expect(DesktopWidgetGeometry.size(.small, rows: 9, usageBlocks: [2]) == CGSize(width: 176, height: 176))
        #expect(DesktopWidgetGeometry.size(.medium, rows: 9, usageBlocks: [2]) == CGSize(width: 440, height: 176))
        let two = DesktopWidgetGeometry.size(.large, rows: 2, usageBlocks: [2])
        let four = DesktopWidgetGeometry.size(.large, rows: 4, usageBlocks: [2])
        #expect(two.width == 440)
        #expect(two.height == NotchLayout.expandedBody(rows: 2, usageBlocks: [2]))
        #expect(four.height - two.height == 2 * NotchLayout.rowHeight)
    }

    @Test func theDefaultSpotIsTheTopRightOfTheVisibleFrame() {
        let geometry = DesktopWidgetGeometry(screen: laptop)
        let offset = geometry.defaultOffset(size: small)
        #expect(offset == CGPoint(x: 1312, y: 57))
        let frame = geometry.frame(offset: offset, size: small)
        #expect(frame.maxX == laptop.visibleFrame.maxX - 24)
        #expect(frame.maxY == laptop.visibleFrame.maxY - 24)
    }

    @Test func clampKeepsTheWholeWidgetInsideTheVisibleFrame() {
        let geometry = DesktopWidgetGeometry(screen: laptop)
        #expect(geometry.clamp(CGPoint(x: -100, y: -100), size: small) == CGPoint(x: 0, y: 33))
        #expect(geometry.clamp(CGPoint(x: 5000, y: 5000), size: small) == CGPoint(x: 1336, y: 736))
        let low = geometry.frame(offset: geometry.clamp(CGPoint(x: 0, y: 5000), size: small), size: small)
        #expect(low.minY == laptop.visibleFrame.minY)
    }

    @Test func aWidgetTallerThanTheScreenKeepsItsTopOnScreen() {
        let short = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                               visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 575),
                               auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0)
        let tall = CGSize(width: 440, height: 900)
        #expect(DesktopWidgetGeometry(screen: short).clamp(CGPoint(x: 10, y: 300), size: tall) == CGPoint(x: 10, y: 25))
    }

    @Test func dragsSnapToTheGridButAnEdgeWins() {
        let geometry = DesktopWidgetGeometry(screen: laptop)
        #expect(geometry.snapped(CGPoint(x: 13, y: 50), size: small) == CGPoint(x: 16, y: 48))
        // 1340 rounds to 1344, past the right edge (1336).
        #expect(geometry.snapped(CGPoint(x: 1340, y: 100), size: small) == CGPoint(x: 1336, y: 104))
    }

    @Test func offsetsAreRelativeToTheirScreenAndRoundTrip() {
        let external = ScreenInfo(frame: CGRect(x: 1512, y: -98, width: 1920, height: 1080),
                                  visibleFrame: CGRect(x: 1512, y: -98, width: 1920, height: 1055),
                                  auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0)
        let geometry = DesktopWidgetGeometry(screen: external)
        let frame = geometry.frame(offset: CGPoint(x: 40, y: 64), size: small)
        #expect(frame.origin == CGPoint(x: 1552, y: 982 - 64 - 176))
        #expect(geometry.offset(of: frame) == CGPoint(x: 40, y: 64))
    }

    // MARK: Setting

    @Test func theSettingIsOffByDefaultAndPersists() {
        let suite = "AgentAwakeDesktop-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = NotchSettings(defaults: defaults)
        #expect(settings.desktopWidget == nil)
        #expect(settings.desktopOffset(display: 7) == nil)
        settings.desktopWidget = .large
        settings.setDesktopOffset(CGPoint(x: 16, y: 48), display: 7)
        settings.desktopDisplay = 7
        let reread = NotchSettings(defaults: defaults)
        #expect(reread.desktopWidget == .large)
        #expect(reread.desktopOffset(display: 7) == CGPoint(x: 16, y: 48))
        #expect(reread.desktopDisplay == 7)
        reread.desktopWidget = nil
        reread.setDesktopOffset(nil, display: 7)
        #expect(NotchSettings(defaults: defaults).desktopWidget == nil)
        #expect(NotchSettings(defaults: defaults).desktopOffset(display: 7) == nil)
    }

    @Test func theHeadlinePutsWhatNeedsYouFirst() {
        #expect(DesktopWidgetView.title(AwakeStatus(working: 2, needsYou: 1), lang: .en) == "1 agent needs you")
        #expect(DesktopWidgetView.title(AwakeStatus(working: 2), lang: .en) == "Agents at work")
        #expect(DesktopWidgetView.title(AwakeStatus(), lang: .en) == "All quiet")
        #expect(DesktopWidgetView.title(AwakeStatus(enabled: false, needsYou: 1), lang: .en) == "Paused")
    }

    // MARK: Window

    /// A demo controller with the notch off, so only the desktop widget is on screen.
    private func controller(_ home: URL) -> (NotchController, NotchModel, NotchSettings) {
        let (_, model, settings) = PanelPreview.make(home: home, isStatic: false)
        settings.showInNotch = false
        let notch = NotchController(model: model, settings: settings)
        notch.frozenClock = true
        notch.start()
        return (notch, model, settings)
    }

    @Test func theWindowExistsOnlyWhileTheSettingIsOnAndSitsUnderNormalWindows() async throws {
        _ = NSApplication.shared
        try #require(!NSScreen.screens.isEmpty)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeDesktop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let (notch, _, settings) = controller(home)
        defer { settings.desktopWidget = nil; notch.reconcileScreens() }
        #expect(notch.desktopWindow == nil)

        settings.desktopWidget = .small
        try await Task.sleep(for: .milliseconds(50))
        let panel = try #require(notch.desktopWindow)
        #expect(panel.level == DesktopPanel.desktopLevel)
        #expect(panel.level < .normal)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!panel.canBecomeKey)
        #expect(panel.frame.size == CGSize(width: 176, height: 176))

        settings.desktopWidget = .medium
        try await Task.sleep(for: .milliseconds(50))
        #expect(notch.desktopWindow === panel)
        #expect(panel.frame.size == CGSize(width: 440, height: 176))
        let visible = try #require(panel.screen?.visibleFrame)
        #expect(visible.contains(panel.frame))

        settings.desktopWidget = nil
        try await Task.sleep(for: .milliseconds(50))
        #expect(notch.desktopWindow == nil)
        #expect(!panel.isVisible)
    }

    private func send(_ type: NSEvent.EventType, _ point: CGPoint, to panel: NSPanel) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSApp.sendEvent(event)
    }

    @Test func aClickOnARowFocusesItsSession() async throws {
        _ = NSApplication.shared
        try #require(!NSScreen.screens.isEmpty)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeDesktop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let (notch, model, settings) = controller(home)
        defer { settings.desktopWidget = nil; notch.reconcileScreens() }
        var focused: [String] = []
        model.onFocus = { focused.append($0.id) }
        settings.desktopWidget = .medium
        try await Task.sleep(for: .milliseconds(300))
        let panel = try #require(notch.desktopWindow)
        let before = panel.frame

        // The first row: 40pt headline, then 32pt rows (window coordinates are y-up).
        let row = CGPoint(x: 220, y: panel.frame.height - 40 - 16)
        try send(.leftMouseDown, row, to: panel)
        try send(.leftMouseUp, row, to: panel)
        try await Task.sleep(for: .milliseconds(100))
        #expect(focused == [model.listSessions[0].id])
        #expect(panel.frame == before)
    }

    @Test func aDragMovesTheWidgetSnapsItAndRemembersTheSpot() async throws {
        _ = NSApplication.shared
        try #require(!NSScreen.screens.isEmpty)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeDesktop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let (notch, model, settings) = controller(home)
        defer { settings.desktopWidget = nil; notch.reconcileScreens() }
        var focused = 0
        model.onFocus = { _ in focused += 1 }
        settings.desktopWidget = .small
        try await Task.sleep(for: .milliseconds(50))
        let panel = try #require(notch.desktopWindow)
        let screen = try #require(panel.screen)
        let geometry = DesktopWidgetGeometry(screen: ScreenInfo(screen))
        let start = geometry.offset(of: panel.frame)

        // Screen points, sent in the window's coordinates at the time (the window moves under the pointer).
        let grab = CGPoint(x: panel.frame.minX + 88, y: panel.frame.minY + 88)
        for (type, dx, dy) in [(NSEvent.EventType.leftMouseDown, 0.0, 0.0), (.leftMouseDragged, -18, -28),
                                (.leftMouseDragged, -37, -37), (.leftMouseUp, -37, -37)] {
            try send(type, CGPoint(x: grab.x + dx - panel.frame.minX, y: grab.y + dy - panel.frame.minY), to: panel)
        }

        // 37 left and 37 down in all, then onto the 8pt grid.
        let expected = geometry.snapped(CGPoint(x: start.x - 37, y: start.y + 37), size: panel.frame.size)
        #expect(settings.desktopOffset(display: screen.displayID) == expected)
        #expect(settings.desktopDisplay == screen.displayID)
        #expect(panel.frame == geometry.frame(offset: expected, size: panel.frame.size))
        #expect(focused == 0)
    }
}
