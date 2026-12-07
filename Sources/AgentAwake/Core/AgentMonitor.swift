import Foundation
import Observation

/// Merges the detection sources into one list of sessions, feeds `ActivityTimeline`, and answers "is any session
/// active?" for `SleepGuard`.
///
/// Merge rules:
/// - Claude Code: one `claude:<sessionId>` session per session id seen in `~/.claude/sessions/*.json` (live pid) or
///   in the hook event files. Hook events give the state (richer); the sessions file gives title, folder and pid, and
///   overrides the hook state only when it is newer and disagrees about whether a turn runs (an interrupted turn
///   fires no `Stop`). A `claude` process whose pid has a sessions file is merged into that session.
/// - Hook events count only while the Claude hooks are installed and a `claude` process runs. With no `claude`
///   process, every event file left is from a crashed session and is deleted. When every running `claude` process
///   has a sessions file, hook-only sessions are dead and dropped.
/// - Remaining `claude` processes (older Claude Code without sessions files) are `.idle` with the hooks installed
///   and `.working` without (v1).
/// - `codex` processes are matched to the newest rollouts (`CodexSource`); unmatched ones stay process sessions.
/// - `cursor-agent` processes only mean "open"; Cursor turns come from `CursorSource`.
@Observable
@MainActor
final class AgentMonitor {
    /// Every session the sources see right now, in source order (processes, Claude, Codex, Cursor).
    private(set) var sessions: [AgentSession] = []
    private(set) var hooksInstalled = false
    /// The opt-in Codex `PermissionRequest` hook is in `~/.codex/hooks.json`.
    private(set) var codexHookInstalled = false

    // The v1 panel's counters, derived from the same refresh as `sessions`.

    /// Open agents per tool name (Cursor shown as `cursor` only while it has a live turn).
    private(set) var agents: [String: Int] = [:]
    /// Claude Code sessions that keep the Mac awake (working, needs you, stuck).
    private(set) var claudeWorking = 0
    /// Cursor agent sessions with recent local activity (transcript / store WAL).
    private(set) var cursorWorking = 0

    /// Per-session minute buckets and the 7-day store.
    let timeline: ActivityTimeline

    /// True while any session should keep the Mac awake.
    var isAnyActive: Bool { sessions.contains { $0.state.keepsAwake } }

    /// Sessions for the notch, in row order (design.md §5): needs you, failed/stuck, working (earliest start first),
    /// done. Idle sessions are left out (lists only). A `done` session stays until it turns idle; the UI fades it
    /// out using `stateSince`.
    var notchSessions: [AgentSession] {
        sessions.filter { $0.state != .idle }.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            let a = $0.turnStartedAt ?? $0.startedAt ?? .distantPast, b = $1.turnStartedAt ?? $1.startedAt ?? .distantPast
            return a != b ? a < b : $0.id < $1.id
        }
    }

    /// The session needing you longest, if any (for the hero and the needs-you live activity).
    var needsYou: [AgentSession] { notchSessions.filter { $0.rank == 0 } }

    @ObservationIgnored private let processes: ProcessSource
    @ObservationIgnored private let claudeHooks: ClaudeHookSource
    @ObservationIgnored private let claudeSessions: ClaudeSessionSource
    @ObservationIgnored private let cursor: CursorSource
    @ObservationIgnored private let codex: CodexSource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastProcesses: [AgentSession] = []
    @ObservationIgnored private var lastStates: [String: AgentState] = [:]
    @ObservationIgnored private var watch: FileWatch?

    init(processes: ProcessSource, claudeHooks: ClaudeHookSource, claudeSessions: ClaudeSessionSource,
         cursor: CursorSource, codex: CodexSource, timeline: ActivityTimeline, now: @escaping () -> Date = Date.init) {
        self.processes = processes
        self.claudeHooks = claudeHooks
        self.claudeSessions = claudeSessions
        self.cursor = cursor
        self.codex = codex
        self.timeline = timeline
        self.now = now
    }

    /// The app's monitor: real home directory, process table and `activity.json`.
    static func live() -> AgentMonitor {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AgentMonitor(processes: ProcessSource(table: .live, defaults: .standard),
                            claudeHooks: ClaudeHookSource(bridge: HookBridge(home: home)),
                            claudeSessions: .live(home: home),
                            cursor: CursorSource(bridge: .live),
                            codex: .live(home: home),
                            timeline: ActivityTimeline(storeURL: ActivityTimeline.liveStoreURL(home: home)))
    }

    // MARK: Refresh

    /// Scans processes and every file source once, then republishes. Called by `SleepGuard`'s 5 s poll.
    func refresh(now: Date) {
        lastProcesses = processes.sessions(at: now)
        update(now: now)
        watch?.refreshPaths(watchedDirectories)
    }

    /// Re-reads the file sources with the last process scan. Called when a watched folder changes. Rescans the
    /// processes when the last scan saw no `claude`/`codex` (a session that just started must not look crashed).
    func refreshFiles(now: Date) {
        if !lastProcesses.contains(where: { $0.tool == "claude" || $0.tool == "codex" }) {
            lastProcesses = processes.sessions(at: now)
        }
        update(now: now)
    }

    private func update(now: Date) {
        var processSessions = lastProcesses
        hooksInstalled = claudeHooks.isInstalled()
        codexHookInstalled = claudeHooks.bridge.isCodexHookInstalled()

        // Claude Code
        let claudeProcesses = processSessions.filter { $0.tool == "claude" }
        var hookStates: [String: HookSessionState] = [:]
        if claudeProcesses.isEmpty {
            claudeHooks.clear()
        } else if hooksInstalled {
            hookStates = claudeHooks.poll(now: now)
        }
        let files = claudeProcesses.isEmpty ? [:] : claudeSessions.read()
        let filePids = Set(files.values.map(\.pid))
        let allAccounted = !claudeProcesses.isEmpty && claudeProcesses.allSatisfy { $0.pid.map(filePids.contains) ?? false }
        if allAccounted {
            for id in hookStates.keys where files[id] == nil {
                claudeHooks.drop(id)
                hookStates[id] = nil
            }
        }
        var claudeSessionsList: [AgentSession] = []
        for id in Set(files.keys).union(hookStates.keys).sorted() {
            claudeSessionsList.append(Self.claudeSession(id: id, file: files[id], hook: hookStates[id], now: now))
        }
        processSessions.removeAll { $0.tool == "claude" && $0.pid.map(filePids.contains) == true }
        if hooksInstalled {
            for i in processSessions.indices where processSessions[i].tool == "claude" { processSessions[i].state = .idle }
        }

        // Codex
        let codexOpen = processSessions.filter { $0.tool == "codex" }.count
        let codexSessions = codex.sessions(at: now, openProcesses: codexOpen)
        var codexToDrop = codexSessions.count
        processSessions.removeAll { session in
            guard session.tool == "codex", codexToDrop > 0 else { return false }
            codexToDrop -= 1
            return true
        }

        // Cursor
        let cursorSessions = cursor.sessions(at: now)

        let merged = processSessions + claudeSessionsList + codexSessions + cursorSessions
        sessions = merged
        claudeWorking = claudeSessionsList.filter { $0.state.keepsAwake }.count
        cursorWorking = cursorSessions.count
        agents = Self.openCounts(processes: lastProcesses, cursorWorking: cursorWorking)

        feedTimeline(merged, now: now)
    }

    private func feedTimeline(_ sessions: [AgentSession], now: Date) {
        for event in claudeHooks.takeEvents() + codex.takeEvents() + cursor.takeEvents() { timeline.record(event) }
        var states: [String: AgentState] = [:]
        for session in sessions {
            states[session.id] = session.state
            if lastStates[session.id] != session.state {
                timeline.record(ActivityEvent(sessionID: session.id, at: session.stateSince ?? now, kind: .state(session.state)))
            }
        }
        lastStates = states
        timeline.observe(sessions, now: now)
        timeline.saveIfDue(now: now)
    }

    /// One Claude Code session from its sessions file and/or its hook state.
    nonisolated static func claudeSession(id: String, file: ClaudeSessionFile?, hook: HookSessionState?, now: Date) -> AgentSession {
        let (state, since) = claudeState(file: file, hook: hook, now: now)
        return AgentSession(id: "claude:\(id)", tool: "claude", title: file?.name, cwd: file?.cwd ?? hook?.cwd,
                            state: state, startedAt: file?.startedAt ?? hook?.startedAt, lastEvent: hook?.lastEvent,
                            pid: file?.pid, lastTool: hook?.lastTool, stateSince: since, turnStartedAt: hook?.turnStartedAt)
    }

    /// Hook events win; the sessions file wins only when it is more than 2 s newer than the last hook event and
    /// disagrees about whether a turn runs.
    nonisolated static func claudeState(file: ClaudeSessionFile?, hook: HookSessionState?, now: Date) -> (AgentState, Date?) {
        let hookState = hook.map { $0.state(at: now) }
        guard let file, file.status != nil else {
            return hookState.map { ($0.state, $0.since) } ?? (.idle, file?.startedAt)
        }
        guard let hook, let hookState else { return (file.state, file.statusUpdatedAt) }
        if let fileAt = file.statusUpdatedAt, fileAt > (hook.lastEvent ?? .distantPast).addingTimeInterval(2) {
            if file.state == .idle, hookState.state == .working || hookState.state == .stuck { return (.idle, fileAt) }
            if file.state == .working, !hookState.state.keepsAwake { return (.working, fileAt) }
        }
        return (hookState.state, hookState.since)
    }

    // MARK: Watching

    /// Folders whose changes trigger `refreshFiles`: the hook events, `~/.claude/sessions`, the Cursor projects and
    /// the Codex sessions. Only folders that exist are watched; the list is re-checked on every poll.
    var watchedDirectories: [URL] {
        [claudeHooks.bridge.eventsDir, claudeSessions.dir, cursor.bridge.projectsRoot, codex.sessionsRoot]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Starts reacting to file changes within ~0.3 s. The 5 s poll keeps running in `SleepGuard`.
    func startWatching() {
        try? FileManager.default.createDirectory(at: claudeHooks.bridge.eventsDir, withIntermediateDirectories: true)
        watch = FileWatch(paths: watchedDirectories) { [weak self] in
            guard let self else { return }
            refreshFiles(now: now())
        }
    }

    func stopWatching() { watch = nil }

    // MARK: Hooks

    /// Installs (or migrates) the Claude Code hooks. Returns an error message on failure.
    func installHooks() -> String? { claudeHooks.install() }

    /// Turns the opt-in Codex `PermissionRequest` hook on or off. Returns an error message on failure.
    func setCodexHook(_ on: Bool) -> String? {
        let error = on ? claudeHooks.bridge.installCodexHook() : claudeHooks.bridge.uninstallCodexHook()
        codexHookInstalled = claudeHooks.bridge.isCodexHookInstalled()
        return error
    }

    /// Open agents per tool, as the v1 panel shows them. Cursor cloud workers (`cursor-agent`) exec a versioned
    /// `node` and linger while idle, so they are hidden unless Cursor has a live turn, and then shown as `cursor`.
    nonisolated static func openCounts(processes: [AgentSession], cursorWorking: Int) -> [String: Int] {
        var open = processes.reduce(into: [String: Int]()) { $0[$1.tool, default: 0] += 1 }
        let cursorOpen = open.removeValue(forKey: "cursor-agent") ?? 0
        if cursorWorking > 0 { open["cursor"] = max(cursorOpen, cursorWorking) }
        return open
    }

    // MARK: Previews

    /// Replaces the session list without reading any source (`NotchPreview`).
    func showPreview(_ sessions: [AgentSession], hooksInstalled: Bool = true) {
        self.sessions = sessions
        self.hooksInstalled = hooksInstalled
        claudeWorking = sessions.filter { $0.tool == "claude" && $0.state.keepsAwake }.count
        cursorWorking = sessions.filter { $0.tool == "cursor" && $0.state.keepsAwake }.count
        agents = sessions.reduce(into: [:]) { $0[$1.tool, default: 0] += 1 }
    }
}
