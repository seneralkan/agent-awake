import Foundation
import Testing
@testable import AgentAwake

/// The per-session model: what `AgentMonitor` publishes, and how the sources map onto sessions.
@MainActor
@Suite struct AgentMonitorTests {
    let world = World()

    @Test func stateDecidesWhoKeepsTheMacAwake() {
        #expect(AgentState.working.keepsAwake)
        #expect(!AgentState.needsYou(.permission).keepsAwake)
        #expect(!AgentState.needsYou(.input).keepsAwake)
        #expect(AgentState.stuck.keepsAwake)
        #expect(!AgentState.done.keepsAwake)
        #expect(!AgentState.idle.keepsAwake)
        #expect(!AgentState.failed.keepsAwake)
    }

    @Test func noSessionsWhenNothingRuns() {
        let monitor = world.makeMonitor()
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.isEmpty)
        #expect(!monitor.isAnyActive)
        #expect(monitor.agents.isEmpty)
    }

    @Test func processSessionsCarryPidAndTool() {
        let monitor = world.makeMonitor()
        let codex = world.launch("codex")
        let gemini = world.launch("node", path: "/opt/gemini/versions/1.2/node")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions == [
            AgentSession(id: "process:\(codex)", tool: "codex", state: .working, pid: codex),
            AgentSession(id: "process:\(gemini)", tool: "gemini", state: .working, pid: gemini),
        ])
        #expect(monitor.isAnyActive)
    }

    @Test func claudeWithHooksSplitsIntoOpenProcessesAndWorkingTurns() {
        world.installHooks()
        let monitor = world.makeMonitor()
        let p1 = world.launch("claude")
        let p2 = world.launch("claude")
        let marked = world.clock - 20
        world.busyMarker("s-1", modified: marked)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions == [
            AgentSession(id: "process:\(p1)", tool: "claude", state: .idle, pid: p1),
            AgentSession(id: "process:\(p2)", tool: "claude", state: .idle, pid: p2),
            AgentSession(id: "claude:s-1", tool: "claude", state: .working, startedAt: marked, lastEvent: marked,
                         stateSince: marked, turnStartedAt: marked),
        ])
        #expect(monitor.agents == ["claude": 2])
        #expect(monitor.claudeWorking == 1)
        #expect(monitor.isAnyActive)
    }

    @Test func claudeWithoutHooksIsAWorkingProcess() {
        let monitor = world.makeMonitor()
        let pid = world.launch("claude")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions == [AgentSession(id: "process:\(pid)", tool: "claude", state: .working, pid: pid)])
        #expect(!monitor.hooksInstalled)
    }

    @Test func cursorSessionsUseTheNewestFreshFile() {
        let monitor = world.makeMonitor()
        let worker = world.launch("cursor-agent")
        world.cursorTranscript("agent-a", modified: world.clock - 60)
        world.cursorStore("agent-a", modified: world.clock - 10)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions == [
            AgentSession(id: "process:\(worker)", tool: "cursor-agent", state: .idle, pid: worker),
            AgentSession(id: "cursor:agent-a", tool: "cursor", state: .working, lastEvent: world.clock - 10),
        ])
        #expect(monitor.agents == ["cursor": 1])
    }

    @Test func idleCursorWorkerIsASessionButNotActive() {
        let monitor = world.makeMonitor()
        world.launch("cursor-agent")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.state) == [.idle])
        #expect(!monitor.isAnyActive)
        #expect(monitor.agents.isEmpty)
    }

    @Test func openCountsMatchV1() {
        func process(_ tool: String) -> AgentSession { AgentSession(id: UUID().uuidString, tool: tool, state: .working) }
        let ps = [process("claude"), process("cursor-agent"), process("cursor-agent")]
        #expect(AgentMonitor.openCounts(processes: ps, cursorWorking: 0) == ["claude": 1])
        #expect(AgentMonitor.openCounts(processes: ps, cursorWorking: 1) == ["claude": 1, "cursor": 2])
        #expect(AgentMonitor.openCounts(processes: ps, cursorWorking: 4) == ["claude": 1, "cursor": 4])
    }

    @Test func guardReadsActivityOnlyFromItsMonitor() {
        let guardian = world.makeGuard()
        world.launch("aider")
        guardian.tick()
        #expect(guardian.monitor.isAnyActive)
        #expect(guardian.monitor.sessions.count == 1)
        #expect(world.power.setCalls == [true])
    }

    @Test func installHooksGoesThroughTheMonitor() {
        let guardian = world.makeGuard()
        #expect(!guardian.monitor.hooksInstalled)
        guardian.installHooks()
        #expect(guardian.lastError == nil)
        #expect(guardian.monitor.hooksInstalled)
        #expect(world.hooks.isInstalled())
    }
}
