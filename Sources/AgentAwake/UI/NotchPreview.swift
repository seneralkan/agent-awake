import Foundation

/// Fixed demo data for notch screenshots and SwiftUI previews: six sessions in different states with filled
/// 12-minute strips, a plausible 7-day heatmap and usage numbers. Deterministic: the same `now` gives the same
/// scene. Reads no real agent, writes no file and no defaults.
@MainActor
enum NotchPreview {
    struct Scene {
        let monitor: AgentMonitor
        let usage: UsageService
        let now: Date
        var timeline: ActivityTimeline { monitor.timeline }
    }

    /// Thursday 2026-12-03 14:37:20 UTC.
    nonisolated static let referenceDate = Date(timeIntervalSince1970: 1_796_309_840)

    static func make(now: Date = referenceDate, calendar: Calendar = .current) -> Scene {
        let nowValue = now
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeNotchPreview-unused")
        let timeline = ActivityTimeline(storeURL: nil, calendar: calendar, now: { nowValue })
        let hooks = HookBridge(home: missing)
        let monitor = AgentMonitor(
            processes: ProcessSource(table: ProcessTable(pids: { [] }, name: { _ in nil }, path: { _ in nil }),
                                     defaults: UserDefaults(suiteName: missing.appendingPathComponent("defaults").path)!),
            claudeHooks: ClaudeHookSource(bridge: hooks),
            claudeSessions: ClaudeSessionSource(dir: missing, isAlive: { _ in false }),
            cursor: CursorSource(bridge: CursorBridge(projectsRoot: missing), resolveFolder: { _ in nil }),
            codex: CodexSource(sessionsRoot: missing, hookEventsDir: missing, calendar: calendar),
            timeline: timeline, now: { nowValue })

        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let sessions = [
            AgentSession(id: "claude:demo-billing", tool: "claude", title: "billing-migration", cwd: "/Users/me/code/billing",
                         state: .needsYou(.permission), startedAt: ago(48), lastEvent: ago(2.2), pid: 501,
                         lastTool: "Bash", stateSince: ago(2.2), turnStartedAt: ago(14)),
            AgentSession(id: "claude:demo-gateway", tool: "claude", title: "api-gateway", cwd: "/Users/me/code/api-gateway",
                         state: .working, startedAt: ago(95), lastEvent: ago(0.1), pid: 502,
                         lastTool: "Edit", stateSince: ago(31), turnStartedAt: ago(31)),
            AgentSession(id: "codex:demo-docs", tool: "codex", cwd: "/Users/me/code/docs-site",
                         state: .working, startedAt: ago(20), lastEvent: ago(0.3),
                         lastTool: "shell", stateSince: ago(9), turnStartedAt: ago(9)),
            AgentSession(id: "cursor:demo-web", tool: "cursor", cwd: "/Users/me/code/web-app",
                         state: .working, lastEvent: ago(0.5), stateSince: ago(6)),
            AgentSession(id: "claude:demo-infra", tool: "claude", title: "infra", cwd: "/Users/me/code/infra",
                         state: .failed, startedAt: ago(40), lastEvent: ago(3), pid: 503,
                         lastTool: "Bash", stateSince: ago(3), turnStartedAt: ago(12)),
            AgentSession(id: "process:504", tool: "gemini", state: .working, pid: 504, stateSince: ago(4)),
            AgentSession(id: "claude:demo-notes", tool: "claude", title: "notes", cwd: "/Users/me/notes",
                         state: .done, startedAt: ago(30), lastEvent: ago(0.05), pid: 505,
                         lastTool: "Write", stateSince: ago(0.05), turnStartedAt: ago(7)),
        ]

        // Strips: a fixed tick pattern per session (ticks per minute, oldest first).
        let patterns: [String: [Int]] = [
            "claude:demo-billing": [0, 3, 8, 12, 6, 9, 14, 11, 4, 2, 0, 0],
            "claude:demo-gateway": [5, 9, 16, 22, 18, 7, 3, 0, 6, 14, 25, 19],
            "codex:demo-docs": [0, 0, 0, 0, 2, 6, 9, 4, 1, 0, 3, 8],
            "cursor:demo-web": [0, 0, 0, 0, 0, 0, 1, 4, 7, 12, 9, 15],
            "claude:demo-infra": [2, 5, 9, 4, 6, 3, 8, 2, 0, 0, 0, 0],
            "process:504": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            "claude:demo-notes": [0, 0, 0, 0, 0, 4, 10, 13, 8, 6, 11, 3],
        ]
        let minute = ActivityTimeline.minute(now)
        for session in sessions {
            let ticks = patterns[session.id] ?? []
            for (i, count) in ticks.enumerated() {
                let start = Date(timeIntervalSince1970: TimeInterval((minute - 11 + i) * 60))
                for slot in 0..<min(count, ActivityTimeline.maxTicksPerMinute) {
                    let at = start.addingTimeInterval(TimeInterval(slot * ActivityTimeline.slotSeconds))
                    if at <= now { timeline.record(ActivityEvent(sessionID: session.id, at: at, kind: .tick)) }
                }
            }
        }
        // Process-only and quiet minutes of working sessions are `cell1`: mark the last minutes working.
        for session in sessions where session.state == .working {
            for back in 0..<6 {
                timeline.record(ActivityEvent(sessionID: session.id, at: now.addingTimeInterval(TimeInterval(-back * 60)),
                                              kind: .state(.working)))
            }
        }
        timeline.observe(sessions, now: now)
        timeline.showPreviewWeek(now: now) { dayOffset, hour in
            // Working hours, a quiet weekend-like day, and a lid-closed overnight run.
            if dayOffset == 3 { return hour >= 10 && hour <= 12 ? 20 : 0 }
            if hour >= 9 && hour <= 18 { return [12, 35, 60, 95, 140, 70, 48, 22, 80, 110][(hour + dayOffset * 3) % 10] }
            if dayOffset == 1 && hour <= 5 { return 55 }
            return hour == 21 || hour == 22 ? 15 : 0
        }
        monitor.showPreview(sessions)

        let usage = UsageService(providers: [], defaults: UserDefaults(suiteName: missing.appendingPathComponent("usage").path)!,
                                 now: { nowValue })
        usage.showPreview([
            UsageSnapshot(provider: .claude, windows: [
                UsageWindow(label: "5h", minutes: 300, usedPercent: 62, resetsAt: now.addingTimeInterval(108 * 60)),
                UsageWindow(label: "7d", minutes: 10080, usedPercent: 41, resetsAt: now.addingTimeInterval(3 * 86400 + 5 * 3600)),
            ], plan: "max", fetchedAt: now.addingTimeInterval(-4 * 60)),
            UsageSnapshot(provider: .codex, windows: [
                UsageWindow(label: "5h", minutes: 300, usedPercent: 23, resetsAt: now.addingTimeInterval(201 * 60)),
                UsageWindow(label: "7d", minutes: 10080, usedPercent: 84, resetsAt: now.addingTimeInterval(2 * 86400)),
            ], plan: "plus", fetchedAt: now.addingTimeInterval(-60)),
            UsageSnapshot(provider: .cursor, windows: [
                UsageWindow(label: "mo", minutes: 44640, usedPercent: 31, resetsAt: now.addingTimeInterval(26 * 86400),
                            spend: UsageSpend(cents: 2480, limitCents: 8000)),
            ], plan: "pro", fetchedAt: now.addingTimeInterval(-3 * 60)),
        ])
        return Scene(monitor: monitor, usage: usage, now: now)
    }
}
