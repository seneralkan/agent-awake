import Foundation

/// One agent session as the app understands it: what it is, where it runs, and what it is doing.
///
/// Sources fill in what they can see; everything except `id`, `tool` and `state` is optional because v1-era
/// sources (process table, hook markers, Cursor file mtimes) don't know titles, folders or host apps yet.
struct AgentSession: Identifiable, Equatable, Sendable {
    /// Unique across sources, prefixed by the source (`process:<pid>`, `claude:<session_id>`, `cursor:<agent-id>`).
    var id: String
    /// Agent tool name: `claude`, `codex`, `cursor`, `cursor-agent`, `gemini`, …
    var tool: String
    var title: String?
    /// Working directory of the session, when known.
    var cwd: String?
    var state: AgentState
    var startedAt: Date?
    /// Time of the last signal from the session (hook call, file write), when known.
    var lastEvent: Date?
    var pid: pid_t?
    /// Bundle id of the app that owns the session (terminal or IDE), when known. Filled in Phase 4.
    var hostApp: String?
    /// Last tool the agent called (`Bash`, `Edit`, …), from hook events. For a session that needs approval,
    /// the tool waiting for it.
    var lastTool: String?
    /// When the session entered its current `state`. Drives the duration column ("waited 2m", "Done" fade-out).
    var stateSince: Date?
    /// When the current (or last) turn started, for "Working · 14m" and "Done · 31m".
    var turnStartedAt: Date?

    /// Title shown in rows: the session name, else the last folder of `cwd`, else the tool.
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let cwd, !cwd.isEmpty, cwd != "/" { return (cwd as NSString).lastPathComponent }
        return tool
    }

    /// Row order in the notch (design.md §5): needs you, failed/stuck, working, done, idle. Lower sorts first.
    var rank: Int {
        switch state {
        case .needsYou: 0
        case .failed, .stuck: 1
        case .working: 2
        case .done: 3
        case .idle: 4
        }
    }
}

/// States of the session state machine: `working → needsYou → done → idle`, plus `failed` and `stuck`.
///
/// Phase 1 sources only report `working` and `idle`; the other transitions are driven by hook events in Phase 2.
/// The notch's animations are driven only by this state.
enum AgentState: Equatable, Hashable, Sendable {
    /// Working on a turn.
    case working
    /// Blocked on the user: a permission prompt or a question. The only state drawn in amber.
    case needsYou(NeedsYouReason)
    /// The turn finished.
    case done
    /// Open, not working.
    case idle
    /// The turn stopped with an error.
    case failed
    /// Working, but no progress for a while (no event for 10 minutes, or repeated errors on one step).
    case stuck

    enum NeedsYouReason: Equatable, Hashable, Sendable {
        case permission, input
    }

    /// Whether this session should keep the Mac awake. A stuck one may still be running a long step. A session waiting
    /// for you can't make progress until you answer, so it gives sleep back (design.md: "Sleep allowed · 1 agent
    /// needs you"); answering wakes it into `working` again.
    var keepsAwake: Bool {
        switch self {
        case .working, .stuck: true
        case .needsYou, .done, .idle, .failed: false
        }
    }
}
