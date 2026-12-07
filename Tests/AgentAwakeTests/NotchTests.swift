import CoreGraphics
import Foundation
import Testing
@testable import AgentAwake

/// The notch's non-visual rules: geometry from screen rects, row order and overflow, durations, the awake line,
/// live-activity priority and queueing, click-to-focus, and translations.
@Suite struct NotchGeometryTests {
    /// This Mac: 1728 × 1117, notch 771…956, safe area 32.
    let builtIn = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
                             visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1085),
                             auxiliaryTopLeft: CGRect(x: 0, y: 1085, width: 771, height: 32),
                             auxiliaryTopRight: CGRect(x: 956, y: 1085, width: 772, height: 32), safeAreaTop: 32)

    @Test func measuresTheNotchFromTheAuxiliaryAreas() throws {
        let g = try #require(NotchGeometry(screen: builtIn))
        #expect(g.notchWidth == 185)
        #expect(g.notchHeight == 32)
        #expect(g.notchMidX == 863.5)
        #expect(g.collapsedWidth == 321)
        #expect(g.openWidth == 440)
    }

    @Test func windowIsSizedOnceWithAnIntegralOriginAndEvenWidth() throws {
        let g = try #require(NotchGeometry(screen: builtIn))
        let frame = g.windowFrame
        #expect(frame.width == 452)
        #expect(frame.width.truncatingRemainder(dividingBy: 2) == 0)
        #expect(frame.minX == frame.minX.rounded(.down) && frame.minY == frame.minY.rounded(.down))
        #expect(frame.minX == 637)
        #expect(frame.maxY == 1117)
        // The window holds the largest Expanded state.
        #expect(frame.height >= NotchLayout.expandedHeight(band: 32, rows: 99, usageBlocks: [2, 2]))
        // The shape, not the window, centers on the notch.
        #expect(g.centerX == 226.5)
    }

    @Test func shapeRectIncludesTheFlaresAndHangsFromTheTop() throws {
        let g = try #require(NotchGeometry(screen: builtIn))
        let rect = g.shapeRect(width: 321, height: 32)
        #expect(rect.width == 333)
        #expect(rect.midX == 863.5)
        #expect(rect.maxY == 1117)
    }

    @Test func secondScreenOffsetsAreRespected() throws {
        var screen = builtIn
        screen.frame.origin.x = -1728
        let g = try #require(NotchGeometry(screen: screen))
        #expect(g.notchMidX == -1728 + 863.5)
    }

    @Test func screenWithoutANotchHasNoGeometry() {
        let external = ScreenInfo(frame: CGRect(x: 1728, y: 0, width: 2560, height: 1440),
                                  visibleFrame: CGRect(x: 1728, y: 0, width: 2560, height: 1415),
                                  auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0)
        #expect(NotchGeometry(screen: external) == nil)
        #expect(!external.hasNotch)
        #expect(builtIn.hasNotch)
    }

    @Test func pillSitsSixPointsBelowTheMenuBarAndDragsAsLowAsExpandedFits() {
        let external = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                  visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415),
                                  auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0)
        let pill = PillGeometry(screen: external)
        #expect(pill.menuBarHeight == 25)
        let defaultTop: CGFloat = 1440 - 25 - 6
        #expect(pill.defaultTop == defaultTop)
        let frame = pill.windowFrame(offset: .zero)
        #expect(frame.maxY == pill.defaultTop)
        #expect(abs(frame.midX - 1280) <= 1)
        // Dragged far down and sideways: stops where Expanded would reach the bottom of the visible frame.
        let clamped = pill.clamp(CGSize(width: 5000, height: -1400), pillWidth: 128)
        let lowestTop: CGFloat = 0 + 28 + 8 + NotchLayout.maxExpandedBody()
        #expect(lowestTop < 1440 - 120)
        let rightmost: CGFloat = 2560 - 64 - 1280
        #expect(pill.defaultTop + clamped.height == lowestTop)
        #expect(clamped.width == rightmost)
        // Up past the menu bar: stops under it.
        let up = pill.clamp(CGSize(width: 0, height: 100), pillWidth: 128)
        #expect(up.height == 6)
        // A screen too short for Expanded under the pill still gets the top 120pt.
        let short = PillGeometry(screen: ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1024, height: 600),
                                                    visibleFrame: CGRect(x: 0, y: 0, width: 1024, height: 575),
                                                    auxiliaryTopLeft: nil, auxiliaryTopRight: nil, safeAreaTop: 0))
        let shortTop = short.defaultTop + short.clamp(CGSize(width: 0, height: -900), pillWidth: 128).height
        #expect(abs(shortTop - (600 - 120 + 28)) < 0.001, "\(shortTop)")
    }

    @Test func pillWidthMatchesTheSpec() {
        #expect(NotchLayout.pillWidth(gridWidth: 46, usage: true) == 128)
        #expect(NotchLayout.pillWidth(gridWidth: 46, usage: false) == 70)
    }

    @Test func stateHeightsFollowTheLayout() {
        #expect(NotchLayout.peekHeight(band: 32, rows: 3, more: false) == 144)
        #expect(NotchLayout.peekHeight(band: 32, rows: 4, more: true) == 200)
        #expect(NotchLayout.liveHeight(band: 32) == 84)
        #expect(NotchLayout.usageCardHeight(blocks: []) == 48)
        #expect(NotchLayout.usageCardHeight(blocks: [2]) == 96)
        #expect(NotchLayout.usageCardHeight(blocks: [2, 2]) == 193)
        // Rows past 6 scroll inside a 6-row height.
        #expect(NotchLayout.expandedHeight(band: 32, rows: 9, usageBlocks: [2]) ==
                NotchLayout.expandedHeight(band: 32, rows: 6, usageBlocks: [2]))
        let full: CGFloat = 32 + 24 + 4 + 192 + 8 + 24 + 162 + 8 + 24 + 193 + 16 + 44
        #expect(NotchLayout.expandedHeight(band: 32, rows: 6, usageBlocks: [2, 2]) == full)
    }
}

@Suite struct NotchRowsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func session(_ id: String, _ state: AgentState, since: Double = 60, turn: Double? = nil, tool: String = "claude") -> AgentSession {
        AgentSession(id: id, tool: tool, title: id, state: state, stateSince: now.addingTimeInterval(-since),
                     turnStartedAt: turn.map { now.addingTimeInterval(-$0) })
    }

    @Test func collapsedShowsThreeRowsAndSixColumns() {
        let sessions = [session("a", .needsYou(.permission)), session("b", .working), session("c", .working)]
        let layout = NotchRows.collapsed(sessions, now: now)
        #expect(layout.rows.map(\.id) == ["a", "b", "c"])
        #expect(layout.hidden == 0)
        #expect(layout.columns == 6)
    }

    @Test func overflowDropsToFourColumnsAndCountsTheRest() {
        let sessions = [session("a", .failed), session("b", .working), session("c", .working),
                        session("d", .working), session("e", .needsYou(.input))]
        let layout = NotchRows.collapsed(sessions, now: now)
        #expect(layout.rows.count == 3)
        #expect(layout.hidden == 2)
        #expect(layout.columns == 4)
        #expect(layout.hiddenNeedsYou)
    }

    @Test func doneRowsStayThreeSecondsThenLeave() {
        let fresh = session("done", .done, since: 1)
        let old = session("old", .done, since: 5)
        #expect(NotchRows.visible([fresh, old], now: now).map(\.id) == ["done"])
        #expect(NotchRows.nextDoneExpiry([fresh, old], now: now) == now.addingTimeInterval(2))
        #expect(NotchRows.visible([old, session("idle", .idle)], now: now).isEmpty)
    }

    @Test func monitorOrderIsNeedsYouFailedWorkingEarliestFirstThenDone() {
        let order = [session("w2", .working, turn: 60), session("d", .done), session("w1", .working, turn: 600),
                     session("f", .stuck), session("n", .needsYou(.permission))]
            .sorted { $0.rank != $1.rank ? $0.rank < $1.rank
                : ($0.turnStartedAt ?? .distantPast) < ($1.turnStartedAt ?? .distantPast) }
        #expect(order.map(\.id) == ["n", "f", "w1", "w2", "d"])
    }

    @Test func listsAddIdleSessionsButNeverCursorAgentProcesses() {
        let notch = [session("w", .working)]
        let all = notch + [session("i", .idle), session("ca", .idle, tool: "cursor-agent")]
        #expect(NotchRows.list(notchSessions: notch, all: all).map(\.id) == ["w", "i"])
    }
}

@Suite struct DurationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func formatsLikeTheCopySpec() {
        #expect(DurationFormat.short(20, lang: .en) == "<1m")
        #expect(DurationFormat.short(14 * 60 + 30, lang: .en) == "14m")
        #expect(DurationFormat.short(65 * 60, lang: .en) == "1h 05m")
        #expect(DurationFormat.short((2 * 24 + 3) * 3600, lang: .en) == "2d 3h")
        #expect(DurationFormat.hours(minutes: 38 * 60 + 20, lang: .en) == "38h 20m")
        #expect(DurationFormat.hours(minutes: 20, lang: .en) == "20m")
    }

    @Test func arabicUsesItsOwnUnitsWithWesternDigits() {
        #expect(DurationFormat.short(14 * 60, lang: .ar) == "14 د")
        #expect(DurationFormat.short(65 * 60, lang: .ar) == "1 س 05 د")
        #expect(DurationFormat.hours(minutes: 38 * 60 + 20, lang: .ar) == "38 س 20 د")
    }

    @Test func rowDurationDependsOnTheState() {
        func s(_ state: AgentState) -> AgentSession {
            AgentSession(id: "x", tool: "claude", state: state, lastEvent: now.addingTimeInterval(-300),
                         stateSince: now.addingTimeInterval(-120), turnStartedAt: now.addingTimeInterval(-31 * 60))
        }
        #expect(DurationFormat.row(s(.working), now: now, lang: .en) == "31m")       // since the turn started
        #expect(DurationFormat.row(s(.needsYou(.permission)), now: now, lang: .en) == "2m") // how long it waited
        #expect(DurationFormat.row(s(.done), now: now, lang: .en) == "29m")          // the turn's length
        #expect(DurationFormat.row(s(.failed), now: now, lang: .en) == "2m")         // since it stopped
        #expect(DurationFormat.row(s(.stuck), now: now, lang: .en) == "5m")          // since the last activity
    }

    @Test func usageCountdownSwitchesToADayAndTimeAfter24Hours() {
        #expect(UsageText.countdown(now.addingTimeInterval(108 * 60), now: now, lang: .en) == "resets in 1h 48m")
        #expect(UsageText.countdown(now.addingTimeInterval(72 * 60), now: now, lang: .en, capitalized: true) == "Resets in 1h 12m")
        #expect(UsageText.countdown(now.addingTimeInterval(3 * 86400), now: now, lang: .en).hasPrefix("resets "))
        #expect(UsageText.countdown(nil, now: now, lang: .en) == "not available")
        #expect(UsageText.percent(61.6) == "62%")
        #expect(UsageText.percent(nil) == "—")
    }
}

@Suite struct AwakeLineTests {
    @Test func matchesTheCopyTable() {
        #expect(AwakeStatus(sleepDisabled: true, onBattery: true, batteryFloor: 20, working: 2).line(.en)
                == "Awake · 2 agents working · battery floor 20%")
        #expect(AwakeStatus(sleepDisabled: true, working: 1).line(.en) == "Awake · 1 agent working · on power")
        #expect(AwakeStatus().line(.en) == "Sleep allowed · no agents working")
        #expect(AwakeStatus(needsYou: 1).line(.en) == "Sleep allowed · 1 agent needs you")
        #expect(AwakeStatus(batteryBlocked: true, onBattery: true, batteryPercent: 18, batteryFloor: 20).line(.en)
                == "Sleep allowed · battery 18%, below the 20% floor")
        #expect(AwakeStatus(enabled: false, sleepDisabled: true).line(.en) == "Paused · sleep works normally")
    }

    @Test func cellIsAmberForYouRedAtTheFloorWhiteWhileAwake() {
        #expect(AwakeStatus(sleepDisabled: true, needsYou: 1).cell == .needsYou)
        #expect(AwakeStatus(batteryBlocked: true).cell == .battery)
        #expect(AwakeStatus(sleepDisabled: true).cell == .awake)
        #expect(AwakeStatus().cell == .idle)
        #expect(AwakeStatus(enabled: false, needsYou: 1).cell == .idle)
    }
}

@Suite struct LiveActivityTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func event(_ kind: LiveActivity.Kind, _ id: String = "s", at offset: TimeInterval = 0) -> LiveActivity {
        let state: AgentState = switch kind {
        case .needsYou: .needsYou(.permission)
        case .failed: .failed
        default: .done
        }
        return LiveActivity(kind: kind, sessions: [AgentSession(id: id, tool: "claude", title: id, state: state)],
                            at: t0.addingTimeInterval(offset))
    }

    func usage(_ threshold: Int) -> LiveActivity {
        .usage(UsageAlert(provider: .claude, window: UsageWindow(label: "5h", minutes: 300, usedPercent: Double(threshold),
                                                                 resetsAt: t0.addingTimeInterval(3600)),
                          threshold: threshold, at: t0))
    }

    @Test func showsOneAtATimeForThreeSecondsInPriorityOrder() {
        var queue = LiveActivityQueue()
        let shown = queue.push(event(.done, "a"), now: t0, open: false, fullScreen: false)
        #expect(shown)
        queue.push(usage(80), now: t0, open: false, fullScreen: false)
        queue.push(event(.failed, "b"), now: t0, open: false, fullScreen: false)
        queue.push(event(.needsYou, "c"), now: t0, open: false, fullScreen: false)
        queue.push(usage(95), now: t0, open: false, fullScreen: false)
        #expect(queue.current?.kind == .done)
        let early = queue.advance(now: t0.addingTimeInterval(2.9))
        #expect(!early)
        var order: [LiveActivity.Kind] = []
        var clock = t0
        while queue.pending.count > 0 || queue.current != nil {
            clock += 3
            queue.advance(now: clock)
            if let kind = queue.current?.kind { order.append(kind) }
        }
        #expect(order == [.needsYou, .usageCritical, .failed, .usageWarning])
    }

    @Test func sameKindWithinThreeSecondsMerges() {
        var queue = LiveActivityQueue()
        queue.push(event(.done, "api-gateway"), now: t0, open: false, fullScreen: false)
        queue.push(event(.done, "docs-site", at: 1), now: t0.addingTimeInterval(1), open: false, fullScreen: false)
        #expect(queue.current?.sessions.count == 2)
        #expect(queue.pending.isEmpty)
        let lines = queue.current!.lines(.en, now: t0)
        #expect(lines.title == "2 sessions finished")
        #expect(lines.detail == "api-gateway, docs-site")
        // Later than 3 s: queued on its own.
        queue.push(event(.done, "later", at: 5), now: t0.addingTimeInterval(5), open: false, fullScreen: false)
        #expect(queue.pending.count == 1)
    }

    @Test func nothingWhilePeekOrExpandedIsOpen() {
        var queue = LiveActivityQueue()
        let shown = queue.push(event(.needsYou), now: t0, open: true, fullScreen: false)
        #expect(!shown)
        #expect(queue.current == nil && queue.pending.isEmpty)
    }

    @Test func fullScreenOnlyLetsNeedsYouAndCriticalUsageThrough() {
        var queue = LiveActivityQueue()
        queue.push(event(.done), now: t0, open: false, fullScreen: true)
        queue.push(usage(80), now: t0, open: false, fullScreen: true)
        #expect(queue.current == nil)
        queue.push(usage(95), now: t0, open: false, fullScreen: true)
        #expect(queue.current?.kind == .usageCritical)
        queue.push(event(.needsYou), now: t0, open: false, fullScreen: true)
        #expect(queue.pending.map(\.kind) == [.needsYou])
    }

    @Test func copyMatchesTheSpec() {
        let approval = LiveActivity(kind: .needsYou, sessions: [AgentSession(id: "x", tool: "codex", title: "billing-migration",
                                                                              state: .needsYou(.permission), lastTool: "Bash")], at: t0)
        #expect(approval.lines(.en, now: t0) == ("billing-migration", "Needs approval · Bash"))
        let input = LiveActivity(kind: .needsYou, sessions: [AgentSession(id: "x", tool: "claude", title: "b",
                                                                           state: .needsYou(.input))], at: t0)
        #expect(input.lines(.en, now: t0).detail == "Waiting for your input")
        let done = LiveActivity(kind: .done, sessions: [AgentSession(id: "x", tool: "claude", title: "api-gateway", state: .done,
                                                                      stateSince: t0, turnStartedAt: t0.addingTimeInterval(-31 * 60))], at: t0)
        #expect(done.lines(.en, now: t0) == ("api-gateway", "Finished · 31m"))
        #expect(event(.failed, "infra").lines(.en, now: t0) == ("infra", "Stopped with an error"))
        #expect(usage(80).lines(.en, now: t0).title == "Claude 5h at 80%")
        #expect(usage(95).lines(.en, now: t0).detail == "Resets in 1h 00m")
    }

    @Test func transitionsFireOnlyForNewStatesAfterTheFirstLook() {
        var transitions = SessionTransitions()
        func s(_ id: String, _ state: AgentState) -> AgentSession { AgentSession(id: id, tool: "claude", state: state) }
        #expect(transitions.diff([s("a", .needsYou(.permission)), s("b", .working)], now: t0).isEmpty)
        #expect(transitions.diff([s("a", .needsYou(.input)), s("b", .working)], now: t0).isEmpty)
        let fired = transitions.diff([s("a", .working), s("b", .done), s("c", .failed)], now: t0)
        #expect(fired.map(\.kind) == [.done, .failed])
        #expect(transitions.diff([s("a", .needsYou(.permission))], now: t0).map(\.kind) == [.needsYou])
    }
}

@Suite struct HostAppResolverTests {
    /// claude (300) → zsh (200) → login (150) → Terminal (100, an app) → launchd (1).
    let parents: [pid_t: pid_t] = [300: 200, 200: 150, 150: 100, 100: 1, 900: 1, 50: 51, 51: 50]
    let apps: Set<pid_t> = [100]

    var resolver: HostAppResolver {
        let parents = parents, apps = apps
        return HostAppResolver(parent: { parents[$0] }, isApp: { apps.contains($0) })
    }

    @Test func walksUpToTheTerminal() {
        #expect(resolver.hostApp(for: 300) == 100)
        #expect(resolver.hostApp(for: 100) == 100)
    }

    @Test func detachedProcessesAndLoopsResolveToNothing() {
        #expect(resolver.hostApp(for: 900) == nil) // tmux server: parent is launchd
        #expect(resolver.hostApp(for: 50) == nil)  // a cycle
        #expect(resolver.hostApp(for: 777) == nil) // gone
    }

    @Test func depthIsBounded() {
        let deep = HostAppResolver(parent: { $0 + 1 }, isApp: { $0 == 10_000 }, maxDepth: 8)
        #expect(deep.hostApp(for: 2) == nil)
    }
}

@MainActor
@Suite struct NotchCopyTests {
    @Test func everyLanguageHasEveryString() {
        // `0m` / `90m+` are Latin figures and fall back to English outside Arabic.
        let latinOnly: Set<L10nKey> = [.legendMin, .legendMax]
        for lang in Language.allCases {
            let missing = L10nKey.allCases.filter { !lang.has($0) && !(lang != .en && lang != .ar && latinOnly.contains($0)) }
            #expect(missing.isEmpty, "\(lang.rawValue) is missing \(missing)")
        }
    }

    @Test func formatStringsTakeTheirArguments() {
        for lang in Language.allCases {
            #expect(lang.f(.batteryBelowFloor, 18, 20).contains("18"))
            #expect(lang.f(.batteryBelowFloor, 18, 20).contains("20"))
            #expect(lang.f(.a11yUsage, "Claude", "5 hour", 62).contains("62"))
            #expect(lang.f(.liveUsageAt, "Claude", "5h", 80).contains("80"))
        }
    }

    @Test func voiceOverSummaryNamesEveryState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sessions = [
            AgentSession(id: "a", tool: "codex", title: "billing-migration", state: .needsYou(.permission),
                         stateSince: now.addingTimeInterval(-120)),
            AgentSession(id: "b", tool: "claude", title: "api-gateway", state: .working),
        ]
        let cells: (AgentSession) -> [ActivityTimeline.Cell] = { $0.id == "b" ? [.ink(4), .ink(3), .ink(4)] : [.needsYou] }
        let usage = (provider: UsageProviderID.claude, window: UsageWindow(label: "5h", minutes: 300, usedPercent: 62))
        let text = NotchAccessibility.summary(sessions: sessions, cells: cells, now: now, usage: usage, lang: .en)
        #expect(text == "2 agents. billing-migration, codex, needs approval, waiting 2 minutes. "
                + "api-gateway, claude, working, busy. Claude 5 hour usage 62 percent")
    }

    @Test func activityWordComesFromTheLastThreeMinutes() {
        #expect(NotchAccessibility.activityWord([.ink(4), .ink(1), .ink(1), .ink(1)], lang: .en) == "quiet")
        #expect(NotchAccessibility.activityWord([.ink(2), .ink(2), .ink(2)], lang: .en) == "active")
        #expect(NotchAccessibility.activityWord([.ink(3), .ink(4), .ink(3)], lang: .en) == "busy")
    }
}

/// The panel cards that open and close (Sessions, Usage, Settings).
@MainActor
@Suite struct PanelSectionsTests {
    let world = World()

    @Test func onlySessionsIsOpenAtFirst() {
        #expect(NotchSettings(defaults: world.defaults).openSections == [.sessions])
    }

    @Test func toggledSectionsAreRememberedAcrossLaunches() {
        let settings = NotchSettings(defaults: world.defaults)
        settings.toggle(.sessions)
        settings.toggle(.usage)
        settings.toggle(.settings)
        #expect(NotchSettings(defaults: world.defaults).openSections == [.usage, .settings])
    }

    @Test func everyCardCanBeClosed() {
        let settings = NotchSettings(defaults: world.defaults)
        settings.toggle(.sessions)
        #expect(NotchSettings(defaults: world.defaults).openSections.isEmpty)
    }
}
