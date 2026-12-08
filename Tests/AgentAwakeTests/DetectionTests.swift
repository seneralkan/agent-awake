import Foundation
import Testing
@testable import AgentAwake

/// Pins v1 detection as seen through the guard: which processes count, the Claude hook markers, and Cursor.
@MainActor
@Suite struct DetectionTests {
    let world = World()

    // MARK: Processes

    @Test func countsDefaultAgentNamesExactly() {
        let guardian = world.makeGuard()
        for name in ["claude", "codex", "codex", "gemini", "aider", "opencode"] { world.launch(name) }
        world.launch("Claude") // the desktop app: case-sensitive, not an agent
        world.launch("zsh")
        guardian.tick()
        #expect(guardian.monitor.agents == ["claude": 1, "codex": 2, "gemini": 1, "aider": 1, "opencode": 1])
    }

    @Test func resolvesVersionedInstalls() {
        let guardian = world.makeGuard()
        // Claude Code native install: the process name is the version number.
        world.launch("2.1.3", path: "/Users/me/.local/share/claude/versions/2.1.3")
        world.launch("node", path: "/Users/me/.local/share/codex/versions/0.9/node")
        world.launch("node", path: "/usr/local/bin/node")
        world.launch("1.0", path: "/opt/other/versions/1.0") // resolves to "other": not an agent name
        guardian.tick()
        #expect(guardian.monitor.agents == ["claude": 1, "codex": 1])
    }

    @Test func toolNameFromPath() {
        #expect(ProcessScanner.toolName(fromPath: "/a/claude/versions/2.1.3") == "claude")
        #expect(ProcessScanner.toolName(fromPath: "/a/cursor-agent/versions/2025.1/node") == "cursor-agent")
        #expect(ProcessScanner.toolName(fromPath: "/usr/bin/node") == nil)
        #expect(ProcessScanner.toolName(fromPath: "versions/1") == nil)
    }

    @Test func nameMatchSkipsThePathLookup() {
        final class Counter: @unchecked Sendable { var lookups = 0 }
        let counter = Counter()
        let table = ProcessTable(pids: { [1, 2] }, name: { $0 == 1 ? "codex" : "zsh" },
                                 path: { _ in counter.lookups += 1; return "/bin/zsh" })
        #expect(ProcessScanner.count(names: ["codex"], in: table) == ["codex": 1])
        #expect(counter.lookups == 1)
    }

    @Test func customProcessNamesFromDefaults() {
        world.defaults.set(["goose"], forKey: "processNames")
        let guardian = world.makeGuard()
        world.launch("goose")
        world.launch("codex")
        guardian.tick()
        #expect(guardian.monitor.agents == ["goose": 1])
        #expect(world.power.setCalls == [true])
    }

    // MARK: Claude hook events (v1: busy markers)

    @Test func claudeWithoutHooksCountsAsWorking() {
        let guardian = world.makeGuard()
        world.launch("claude")
        guardian.tick()
        #expect(!guardian.monitor.hooksInstalled)
        #expect(guardian.monitor.agents == ["claude": 1])
        #expect(world.power.setCalls == [true])
    }

    @Test func idleClaudeWithHooksDoesNotBlockSleep() {
        world.installHooks()
        let guardian = world.makeGuard()
        world.launch("claude")
        world.launch("claude")
        guardian.tick()
        #expect(guardian.monitor.hooksInstalled)
        #expect(guardian.monitor.agents == ["claude": 2])
        #expect(guardian.monitor.claudeWorking == 0)
        #expect(world.power.setCalls.isEmpty)
        #expect(guardian.heroState == .waiting)
    }

    @Test func workingClaudeWithHooksBlocksSleep() {
        world.installHooks()
        let guardian = world.makeGuard()
        world.launch("claude")
        world.launch("claude")
        world.busyMarker("session-a")
        guardian.tick()
        #expect(guardian.monitor.claudeWorking == 1)
        #expect(world.power.setCalls == [true])

        // Turn ends (v1: marker removed; v2: a `Stop` event): grace, then release.
        world.hookEvent("session-a", "Stop")
        world.advance(30)
        guardian.tick()
        #expect(guardian.monitor.claudeWorking == 0)
        #expect(world.power.setCalls == [true])
        world.advance(30)
        guardian.tick()
        #expect(world.power.setCalls == [true, false])
    }

    @Test func markersAreIgnoredWhileHooksAreNotInstalled() {
        let guardian = world.makeGuard()
        world.launch("claude")
        world.busyMarker("agent-1")
        world.busyMarker("old", modified: world.clock - 4 * 3600)
        guardian.tick()
        // Not read, so not cleaned up either.
        #expect(world.eventFileExists("agent-1"))
        #expect(world.eventFileExists("old"))
    }

    @Test func noClaudeProcessClearsAllMarkers() {
        world.installHooks()
        let guardian = world.makeGuard()
        world.busyMarker("session-a")
        world.launch("codex")
        guardian.tick()
        #expect(guardian.monitor.claudeWorking == 0)
        #expect(!world.eventFileExists("session-a"))
    }

    @Test func staleSessionsStopKeepingTheMacAwakeAfterThreeHours() {
        world.installHooks()
        let guardian = world.makeGuard()
        world.launch("claude")
        world.busyMarker("fresh", modified: world.clock - 3 * 3600)
        world.busyMarker("stale", modified: world.clock - 3 * 3600 - 1)
        guardian.tick()
        #expect(guardian.monitor.claudeWorking == 1)
        #expect(guardian.monitor.sessions.first { $0.id == "claude:stale" }?.state == .idle)
        // Event files untouched for 24 h are deleted.
        world.busyMarker("ancient", modified: world.clock - 24 * 3600 - 1)
        guardian.tick()
        #expect(!world.eventFileExists("ancient"))
        #expect(world.eventFileExists("stale"))
    }

    // MARK: Cursor (`agent-` filter)

    @Test func cursorAgentMarkersDoNotCountAsClaude() {
        world.installHooks()
        let guardian = world.makeGuard()
        world.launch("claude")
        world.busyMarker("agent-123") // Cursor runs Claude's hooks with `agent-…` ids
        guardian.tick()
        #expect(guardian.monitor.claudeWorking == 0)
        #expect(world.power.setCalls.isEmpty)
        #expect(!world.eventFileExists("agent-123"))
    }

    @Test func idleCursorAgentProcessIsHidden() {
        let guardian = world.makeGuard()
        world.launch("node", path: "/Users/me/.local/share/cursor-agent/versions/2025.1/node")
        world.launch("cursor-agent")
        guardian.tick()
        #expect(guardian.monitor.agents.isEmpty)
        #expect(guardian.monitor.cursorWorking == 0)
        #expect(world.power.setCalls.isEmpty)
    }

    @Test func cursorSurfacesOnlyWithALiveTurn() {
        let guardian = world.makeGuard()
        world.launch("cursor-agent")
        world.launch("cursor-agent")
        world.launch("cursor-agent")
        world.cursorTranscript("agent-a")
        guardian.tick()
        #expect(guardian.monitor.cursorWorking == 1)
        #expect(guardian.monitor.agents == ["cursor": 3]) // max(open processes, working sessions)
        #expect(world.power.setCalls == [true])
    }

    @Test func cursorInAppTurnWithoutProcess() {
        let guardian = world.makeGuard()
        world.cursorTranscript("agent-a")
        world.cursorStore("agent-b")
        guardian.tick()
        #expect(guardian.monitor.cursorWorking == 2)
        #expect(guardian.monitor.agents == ["cursor": 2])
    }

    @Test func cursorFreshnessWindowIsNinetySeconds() {
        let guardian = world.makeGuard()
        world.cursorTranscript("agent-a", modified: world.clock - 90)
        world.cursorStore("agent-b", modified: world.clock - 91)
        guardian.tick()
        #expect(guardian.monitor.cursorWorking == 1)
    }

    @Test func cursorCountsDistinctAgentSessionsOnly() {
        let guardian = world.makeGuard()
        world.cursorTranscript("agent-a")
        world.cursorStore("agent-a", file: "store.db") // same session, other file
        world.cursorTranscript("agent-a", project: "other") // same id in another project
        world.cursorTranscript("not-an-agent")
        world.cursorStore("chat-1")
        guardian.tick()
        #expect(guardian.monitor.cursorWorking == 1)
    }
}
