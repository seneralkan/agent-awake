import Foundation
import Testing
@testable import AgentAwake

/// The hook state machine (design.md §6) and how the sessions file is merged with it.
@Suite struct StateMachineTests {
    let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func run(_ events: [(TimeInterval, String, String?, String?)]) -> HookSessionState {
        var state = HookSessionState()
        for (offset, name, tool, type) in events {
            state.apply(HookEvent(ts: at(offset), event: name, cwd: "/w", tool: tool, type: type))
        }
        return state
    }

    @Test func promptWorksAndPermissionNeedsYouImmediately() {
        let s = run([(0, "SessionStart", nil, nil), (5, "UserPromptSubmit", nil, nil), (8, "PreToolUse", "Read", nil),
                     (9, "PostToolUse", "Read", nil), (12, "PermissionRequest", "Bash", nil)])
        #expect(s.state == .needsYou(.permission))
        #expect(s.stateSince == at(12))
        #expect(s.lastTool == "Bash")
        #expect(s.turnStartedAt == at(5))
        #expect(s.startedAt == at(0))
        #expect(s.cwd == "/w")
    }

    @Test func theNextEventClearsNeedsYou() {
        // Allowed: the tool runs.
        var s = run([(0, "UserPromptSubmit", nil, nil), (1, "PermissionRequest", "Bash", nil), (20, "PostToolUse", "Bash", nil)])
        #expect(s.state == .working)
        #expect(s.stateSince == at(20))
        // Denied: no hook fires for Deny; the turn goes on or stops.
        s = run([(0, "UserPromptSubmit", nil, nil), (1, "PermissionRequest", "Bash", nil), (30, "Stop", nil, nil)])
        #expect(s.state == .done)
    }

    @Test func notificationTypes() {
        #expect(run([(0, "Stop", nil, nil), (60, "Notification", nil, "idle_prompt")]).state == .done)
        #expect(run([(0, "UserPromptSubmit", nil, nil), (6, "Notification", nil, "permission_prompt")]).state == .needsYou(.permission))
        #expect(run([(0, "UserPromptSubmit", nil, nil), (6, "Notification", nil, "elicitation_dialog")]).state == .needsYou(.input))
        #expect(run([(0, "UserPromptSubmit", nil, nil), (6, "Notification", nil, "auth_success")]).state == .working)
    }

    @Test func stopFailureFailsAndSessionEndEnds() {
        var s = HookSessionState()
        s.apply(HookEvent(ts: at(0), event: "UserPromptSubmit"))
        s.apply(HookEvent(ts: at(5), event: "StopFailure", error: "rate_limit"))
        #expect(s.state == .failed)
        #expect(s.error == "rate_limit")
        #expect(!s.ended)
        s.apply(HookEvent(ts: at(9), event: "SessionEnd", reason: "prompt_input_exit"))
        #expect(s.ended)
    }

    @Test func repeatedToolFailuresAreStuckUntilASuccess() {
        var s = run([(0, "UserPromptSubmit", nil, nil), (1, "PostToolUseFailure", "Bash", nil), (2, "PostToolUseFailure", "Bash", nil)])
        #expect(s.state == .working)
        s.apply(HookEvent(ts: at(3), event: "PostToolUseFailure", tool: "Bash"))
        #expect(s.state == .stuck)
        s.apply(HookEvent(ts: at(4), event: "PostToolUse", tool: "Bash"))
        #expect(s.state == .working)
        #expect(s.failures == 0)
    }

    @Test func onlyToolAndPromptEventsTick() {
        var s = HookSessionState()
        #expect(s.apply(HookEvent(ts: at(0), event: "SessionStart")) == false)
        #expect(s.apply(HookEvent(ts: at(1), event: "UserPromptSubmit")) == true)
        #expect(s.apply(HookEvent(ts: at(2), event: "PreToolUse")) == true)
        #expect(s.apply(HookEvent(ts: at(3), event: "PostToolUse")) == true)
        #expect(s.apply(HookEvent(ts: at(4), event: "PostToolUseFailure")) == true)
        #expect(s.apply(HookEvent(ts: at(5), event: "PermissionRequest")) == false)
        #expect(s.apply(HookEvent(ts: at(6), event: "Stop")) == false)
    }

    @Test func timeRules() {
        let working = run([(0, "UserPromptSubmit", nil, nil)])
        #expect(working.state(at: at(599)).state == .working)
        #expect(working.state(at: at(600)) == (.stuck, at(600)))
        #expect(working.state(at: at(3 * 3600 + 1)).state == .idle)

        let done = run([(0, "Stop", nil, nil)])
        #expect(done.state(at: at(599)).state == .done)
        #expect(done.state(at: at(600)).state == .idle)

        let waiting = run([(0, "PermissionRequest", "Bash", nil)])
        #expect(waiting.state(at: at(3600)).state == .needsYou(.permission)) // waiting is not stuck
    }

    @Test func toolCallOutsideATurnStartsOne() {
        let s = run([(0, "UserPromptSubmit", nil, nil), (10, "Stop", nil, nil), (100, "PreToolUse", "Bash", nil)])
        #expect(s.state == .working)
        #expect(s.turnStartedAt == at(100))
    }

    // MARK: Merging the sessions file

    private func file(_ status: String?, at seconds: TimeInterval) -> ClaudeSessionFile {
        ClaudeSessionFile(sessionId: "s", pid: 1, cwd: "/w", name: "n", status: status, statusUpdatedAt: at(seconds))
    }

    @Test func hookStateWinsUnlessTheFileIsNewerAndDisagrees() {
        let working = run([(0, "UserPromptSubmit", nil, nil), (10, "PreToolUse", "Bash", nil)])
        // Same turn, file says busy: hooks win.
        #expect(AgentMonitor.claudeState(file: file("busy", at: 5), hook: working, now: at(20)).0 == .working)
        // Interrupted turn (no Stop): the file says idle, newer than the last hook event.
        #expect(AgentMonitor.claudeState(file: file("idle", at: 30), hook: working, now: at(40)) == (.idle, at(30)))
        // Within 2 s the hook state stands.
        #expect(AgentMonitor.claudeState(file: file("idle", at: 11), hook: working, now: at(40)).0 == .working)
        // Done stays done even though the file turns idle right after.
        let done = run([(0, "UserPromptSubmit", nil, nil), (10, "Stop", nil, nil)])
        #expect(AgentMonitor.claudeState(file: file("idle", at: 30), hook: done, now: at(40)).0 == .done)
        // Needs you is kept while the file is idle.
        let waiting = run([(0, "UserPromptSubmit", nil, nil), (10, "PermissionRequest", "Bash", nil)])
        #expect(AgentMonitor.claudeState(file: file("idle", at: 30), hook: waiting, now: at(40)).0 == .needsYou(.permission))
        // A newer busy after done: a turn without a prompt hook.
        #expect(AgentMonitor.claudeState(file: file("busy", at: 30), hook: done, now: at(40)) == (.working, at(30)))
    }

    @Test func idlePromptAfterAnInterruptedTurnLeavesTheFileInCharge() {
        // Esc fires no Stop; the sessions file turns idle; a minute later Claude Code sends idle_prompt.
        let interrupted = run([(0, "UserPromptSubmit", nil, nil), (10, "PreToolUse", "Bash", nil),
                               (90, "Notification", nil, "idle_prompt")])
        #expect(AgentMonitor.claudeState(file: file("idle", at: 30), hook: interrupted, now: at(120)) == (.idle, at(30)))
        // Nor does it reset the no-progress clock of a turn that is still running.
        #expect(interrupted.state(at: at(610)).state == .stuck)
    }

    @Test func fileAloneGivesBusyOrIdle() {
        #expect(AgentMonitor.claudeState(file: file("busy", at: 5), hook: nil, now: at(9)) == (.working, at(5)))
        #expect(AgentMonitor.claudeState(file: file("idle", at: 5), hook: nil, now: at(9)) == (.idle, at(5)))
        #expect(AgentMonitor.claudeState(file: file(nil, at: 5), hook: nil, now: at(9)).0 == .idle)
    }
}
