import Foundation

/// A detection source: reports the sessions it can see right now.
///
/// Sources are polled by `AgentMonitor`, which merges them into one list. A source that can't read its
/// files reports nothing rather than failing, so each one can drop to "unknown" on its own.
/// Sources are called from `AgentMonitor` on the main actor.
///
/// Stateless sources conform to this protocol (`ProcessSource`). Stateful file sources that also emit activity
/// ticks (`ClaudeHookSource`, `CodexSource`, `CursorSource`) are `@MainActor` classes with their own `poll`/`sessions`
/// plus `takeEvents()`, because the monitor merges them with cross-source rules.
protocol AgentSource {
    func sessions(at now: Date) -> [AgentSession]
}
