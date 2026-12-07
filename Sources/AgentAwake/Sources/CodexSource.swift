import Foundation

/// State of one Codex session, reduced from its rollout file (`~/.codex/sessions/YYYY/MM/DD/rollout-*-<id>.jsonl`).
///
/// Turns are bracketed by `event_msg` `task_started` → `task_complete` (done) or `turn_aborted` (idle). Rollouts
/// record no approval requests; needs-you comes only from the opt-in Codex `PermissionRequest` hook.
struct CodexRolloutState: Equatable, Sendable {
    var cwd: String?
    var startedAt: Date?
    /// Time of the newest line.
    var lastLine: Date?
    /// From turn markers; `nil` until one is seen (older CLIs), and the session then counts as working while open.
    var turnState: AgentState?
    var stateSince: Date?
    var turnStartedAt: Date?
    var lastTool: String?

    init() {}

    /// Applies one line. Returns the line's time (an activity tick), or `nil` for a malformed line.
    @discardableResult
    mutating func apply(line: Substring, fallback: Date) -> Date? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        let ts = (object["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601) } ?? fallback
        lastLine = max(lastLine ?? ts, ts)
        let payload = object["payload"] as? [String: Any] ?? [:]
        switch (object["type"] as? String, payload["type"] as? String) {
        case ("session_meta", _):
            cwd = payload["cwd"] as? String ?? cwd
            startedAt = startedAt ?? (payload["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601) } ?? ts
        case ("turn_context", _):
            cwd = payload["cwd"] as? String ?? cwd
        case ("event_msg", "task_started"):
            turnStartedAt = ts
            set(.working, at: ts)
        case ("event_msg", "task_complete"):
            set(.done, at: ts)
        case ("event_msg", "turn_aborted"):
            set(.idle, at: ts)
        case ("response_item", "function_call"), ("response_item", "custom_tool_call"):
            lastTool = payload["name"] as? String ?? lastTool
        default:
            break
        }
        if startedAt == nil { startedAt = ts }
        return ts
    }

    private mutating func set(_ state: AgentState, at ts: Date) {
        guard state != turnState else { return }
        turnState = state
        stateSince = ts
    }
}

/// Codex sessions: running `codex` processes matched to the newest rollout files, whose appended lines (read from
/// the last offset) are activity ticks. With the opt-in Codex hook (`HookBridge.installCodexHook()`), a
/// `PermissionRequest` newer than the rollout's last line makes the session need you.
@MainActor
final class CodexSource {
    /// Only rollouts written within this window are matched to running processes.
    static let recentWithin: TimeInterval = 24 * 60 * 60

    let sessionsRoot: URL
    let hookEventsDir: URL
    private let calendar: Calendar
    private let reader = EventLogReader()
    private var rollouts: [String: CodexRolloutState] = [:]
    /// Session id → newest permission request (time, tool).
    private var permissionRequests: [String: (at: Date, tool: String?)] = [:]
    private var pending: [ActivityEvent] = []

    init(sessionsRoot: URL, hookEventsDir: URL, calendar: Calendar = .current) {
        self.sessionsRoot = sessionsRoot
        self.hookEventsDir = hookEventsDir
        self.calendar = calendar
    }

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CodexSource {
        CodexSource(sessionsRoot: home.appendingPathComponent(".codex/sessions", isDirectory: true),
                    hookEventsDir: HookBridge(home: home).codexEventsDir)
    }

    /// Sessions for up to `openProcesses` running `codex` processes (one per newest recent rollout).
    func sessions(at now: Date, openProcesses: Int) -> [AgentSession] {
        guard openProcesses > 0 else {
            rollouts = [:]
            permissionRequests = [:]
            return []
        }
        readHookEvents(now: now)
        let files = recentRollouts(now: now).prefix(openProcesses)
        var result: [AgentSession] = []
        var kept: [String: CodexRolloutState] = [:]
        for (file, modified) in files {
            let id = Self.sessionID(of: file)
            // A fresh state (first match, or matched again after it was dropped) reads the whole file, not just the
            // lines after the reader's old offset.
            if rollouts[id] == nil { reader.forget(file) }
            var state = rollouts[id] ?? CodexRolloutState()
            for line in reader.newLines(in: file) {
                if let ts = state.apply(line: line, fallback: modified) {
                    pending.append(ActivityEvent(sessionID: "codex:\(id)", at: ts, kind: .tick))
                }
            }
            kept[id] = state
            result.append(session(id: id, state, now: now, file: file))
        }
        rollouts = kept
        return result
    }

    /// Activity ticks collected since the last call.
    func takeEvents() -> [ActivityEvent] {
        defer { pending = [] }
        return pending
    }

    private func session(id: String, _ r: CodexRolloutState, now: Date, file: URL) -> AgentSession {
        var state = r.turnState ?? .working
        var since = r.stateSince ?? r.startedAt
        var tool = r.lastTool
        // The hook's `ts` is a whole second (`date +%s`), rollout lines have milliseconds: a request counts as newer
        // than any line written in the same second (the tool call it asks about comes just before it).
        if let request = permissionRequests[id] ?? permissionRequests[file.lastPathComponent],
           request.at.addingTimeInterval(1) > (r.lastLine ?? .distantPast) {
            state = .needsYou(.permission)
            since = request.at
            tool = request.tool ?? tool
        } else if state.keepsAwake, let last = r.lastLine, now.timeIntervalSince(last) > HookSessionState.staleAfter {
            // v1's stale rule, as for Claude: silent for 3 hours no longer keeps the Mac awake.
            state = .idle
            since = last.addingTimeInterval(HookSessionState.staleAfter)
        } else if state == .working, let last = r.lastLine, now.timeIntervalSince(last) >= HookSessionState.stuckAfter {
            state = .stuck
            since = last.addingTimeInterval(HookSessionState.stuckAfter)
        }
        return AgentSession(id: "codex:\(id)", tool: "codex", cwd: r.cwd, state: state, startedAt: r.startedAt,
                            lastEvent: r.lastLine, lastTool: tool, stateSince: since, turnStartedAt: r.turnStartedAt)
    }

    /// Hook lines from `events/codex/<session_id>.jsonl`; keyed by session id and by rollout file name.
    private func readHookEvents(now: Date) {
        for file in HookBridge.eventFiles(in: hookEventsDir) {
            let id = file.deletingPathExtension().lastPathComponent
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > ClaudeHookSource.deleteAfter {
                try? FileManager.default.removeItem(at: file)
                reader.forget(file)
                continue
            }
            for line in reader.newLines(in: file) {
                guard let event = HookEvent(line: line), event.event == "PermissionRequest" else { continue }
                permissionRequests[id] = (event.ts, event.tool)
                if let transcript = event.transcript {
                    permissionRequests[(transcript as NSString).lastPathComponent] = (event.ts, event.tool)
                }
            }
        }
    }

    /// Rollouts in today's and yesterday's folders modified within `recentWithin`, newest first.
    private func recentRollouts(now: Date) -> [(URL, Date)] {
        var files: [(URL, Date)] = []
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let c = calendar.dateComponents([.year, .month, .day], from: day)
            let dir = sessionsRoot.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
            let entries = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in entries where file.lastPathComponent.hasPrefix("rollout-") && file.pathExtension == "jsonl" {
                guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      now.timeIntervalSince(modified) <= Self.recentWithin else { continue }
                files.append((file, modified))
            }
        }
        return files.sorted { $0.1 > $1.1 }
    }

    /// The session id in a rollout file name: the trailing UUID of `rollout-<date>-<uuid>.jsonl`.
    static func sessionID(of file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent
        let suffix = String(name.suffix(36))
        return UUID(uuidString: suffix) != nil ? suffix : name
    }
}
