import Foundation

/// The state machine of one hook-reported session (design.md §6), reduced from its event lines.
///
/// `UserPromptSubmit`/`PreToolUse`/`PostToolUse` → working; `PermissionRequest` → needs you (permission, immediate);
/// `Notification` dialog types → needs you (input; `idle_prompt` only means the finished turn is waiting for a new
/// prompt, so it changes nothing); any later event clears needs you (Deny
/// fires no hook); `Stop` → done; `StopFailure` → failed; three `PostToolUseFailure`s in a row → stuck;
/// `SessionEnd` → ended. Time-based rules are applied by `state(at:)`.
struct HookSessionState: Equatable, Sendable {
    /// Working with no event for this long → stuck (`No progress`).
    static let stuckAfter: TimeInterval = 10 * 60
    /// A session with no event for this long no longer keeps the Mac awake (v1's stale-marker rule).
    static let staleAfter: TimeInterval = 3 * 60 * 60
    /// `done` turns into `idle` after this long.
    static let doneHold: TimeInterval = 10 * 60
    /// Consecutive tool failures that count as stuck on one step.
    static let failuresForStuck = 3

    /// Notification types that mean the agent is waiting for the user's input.
    static let inputNotifications: Set<String> = ["elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"]
    /// Events that count as an activity tick.
    static let tickEvents: Set<String> = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure"]

    var state: AgentState = .idle
    var stateSince: Date?
    var lastEvent: Date?
    var startedAt: Date?
    var turnStartedAt: Date?
    var cwd: String?
    var lastTool: String?
    /// `StopFailure`'s error (`rate_limit`, `server_error`, …).
    var error: String?
    var failures = 0
    var ended = false

    init() {}

    /// Applies one event. Returns true when it counts as an activity tick.
    @discardableResult
    mutating func apply(_ e: HookEvent) -> Bool {
        if startedAt == nil { startedAt = e.ts }
        // A notification that changes nothing (`idle_prompt`, `auth_success`, …) is not activity either: counting it
        // would reset the stuck and stale clocks and hide a newer idle sessions file (an interrupted turn fires no
        // `Stop`, and `idle_prompt` follows a minute later), keeping the Mac awake for hours.
        if e.event == "Notification", e.type != "permission_prompt", !Self.inputNotifications.contains(e.type ?? "") {
            return false
        }
        lastEvent = max(lastEvent ?? e.ts, e.ts)
        if let cwd = e.cwd, !cwd.isEmpty { self.cwd = cwd }
        switch e.event {
        case "SessionStart":
            if stateSince == nil { stateSince = e.ts }
        case "UserPromptSubmit":
            turnStartedAt = e.ts
            failures = 0
            error = nil
            set(.working, at: e.ts)
        case "PreToolUse":
            lastTool = e.tool ?? lastTool
            work(at: e.ts)
        case "PostToolUse":
            lastTool = e.tool ?? lastTool
            failures = 0
            work(at: e.ts)
        case "PostToolUseFailure":
            lastTool = e.tool ?? lastTool
            failures += 1
            if failures >= Self.failuresForStuck { set(.stuck, at: e.ts) } else { work(at: e.ts) }
        case "PermissionRequest":
            lastTool = e.tool ?? lastTool
            set(.needsYou(.permission), at: e.ts)
        case "Notification":
            if e.type == "permission_prompt" {
                set(.needsYou(.permission), at: e.ts)
            } else if let type = e.type, Self.inputNotifications.contains(type) {
                set(.needsYou(.input), at: e.ts)
            }
        case "Stop":
            failures = 0
            set(.done, at: e.ts)
        case "StopFailure":
            error = e.error
            set(.failed, at: e.ts)
        case "SessionEnd":
            ended = true
        default:
            break
        }
        return Self.tickEvents.contains(e.event)
    }

    /// The state at `now`, with the time-based rules: working with no event for 10 minutes → stuck; a session that
    /// would keep the Mac awake but has been silent for 3 hours → idle; done → idle after `doneHold`.
    func state(at now: Date) -> (state: AgentState, since: Date?) {
        let last = lastEvent ?? now
        if state.keepsAwake, now.timeIntervalSince(last) > Self.staleAfter {
            return (.idle, last.addingTimeInterval(Self.staleAfter))
        }
        if state == .working, now.timeIntervalSince(last) >= Self.stuckAfter {
            return (.stuck, last.addingTimeInterval(Self.stuckAfter))
        }
        if state == .done, let since = stateSince, now.timeIntervalSince(since) >= Self.doneHold {
            return (.idle, since.addingTimeInterval(Self.doneHold))
        }
        return (state, stateSince)
    }

    private mutating func work(at ts: Date) {
        // A tool call outside a turn (a resumed or background run) starts one.
        if !state.keepsAwake { turnStartedAt = ts }
        set(.working, at: ts)
    }

    private mutating func set(_ new: AgentState, at ts: Date) {
        guard new != state || stateSince == nil else { return }
        state = new
        stateSince = ts
    }
}

/// Claude Code sessions from the hook event files (`events/<session_id>.jsonl`, see `HookBridge`), read
/// incrementally. Keeps one `HookSessionState` per session and collects activity ticks for `ActivityTimeline`.
///
/// Only meaningful while the hooks are installed and a `claude` process runs; `AgentMonitor` enforces both.
@MainActor
final class ClaudeHookSource {
    /// Event files untouched this long are deleted.
    static let deleteAfter: TimeInterval = 24 * 60 * 60

    let bridge: HookBridge
    private let reader = EventLogReader()
    private(set) var states: [String: HookSessionState] = [:]
    private var pending: [ActivityEvent] = []

    init(bridge: HookBridge) {
        self.bridge = bridge
    }

    func isInstalled() -> Bool { bridge.isInstalled() }
    func install() -> String? { bridge.install() }

    /// Reads new event lines and returns every live session's reduced state, by session id. Deletes the files of
    /// ended sessions, of Cursor (`agent-…`) sessions, and any untouched for 24 hours.
    func poll(now: Date) -> [String: HookSessionState] {
        var seen: Set<String> = []
        for file in HookBridge.eventFiles(in: bridge.eventsDir) {
            let id = file.deletingPathExtension().lastPathComponent
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if id.hasPrefix("agent-") || modified.map({ now.timeIntervalSince($0) > Self.deleteAfter }) == true {
                remove(file)
                continue
            }
            var state = states[id] ?? HookSessionState()
            for line in reader.newLines(in: file) {
                guard let event = HookEvent(line: line) else { continue }
                if state.apply(event) {
                    pending.append(ActivityEvent(sessionID: "claude:\(id)", at: event.ts, kind: .tick))
                }
            }
            if state.ended {
                remove(file)
                states[id] = nil
                continue
            }
            states[id] = state
            seen.insert(id)
        }
        for id in states.keys where !seen.contains(id) { states[id] = nil }
        return states
    }

    /// Activity ticks collected since the last call.
    func takeEvents() -> [ActivityEvent] {
        defer { pending = [] }
        return pending
    }

    /// Forgets one session and deletes its file (it left the list).
    func drop(_ id: String) {
        remove(bridge.eventsDir.appendingPathComponent("\(id).jsonl"))
        states[id] = nil
    }

    /// Drops every session (no `claude` process runs: anything left is from a crashed session).
    func clear() {
        for file in HookBridge.eventFiles(in: bridge.eventsDir) { reader.forget(file) }
        bridge.clearAll()
        states = [:]
        pending = []
    }

    private func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        reader.forget(file)
    }
}
