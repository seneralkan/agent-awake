import Foundation

/// One activity signal from a source, stamped with the signal's own time (hook `ts`, file mtime, else arrival),
/// so a late read still lands in the right minute. `AgentMonitor` hands these to `ActivityTimeline`.
struct ActivityEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The agent did something (a tool call, a transcript write, a rollout line).
        case tick
        /// The session entered a state.
        case state(AgentState)
    }

    var sessionID: String
    var at: Date
    var kind: Kind
}
