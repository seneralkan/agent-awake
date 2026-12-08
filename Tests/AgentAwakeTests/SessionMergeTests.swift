import Foundation
import Testing
@testable import AgentAwake

/// One session per agent run across sources: Claude (sessions file + hooks + process), Codex, Cursor.
@MainActor
@Suite struct SessionMergeTests {
    let world = World()

    // MARK: Claude Code

    @Test func workingClaudeIsOneSessionWithTitleAndFolder() {
        world.installHooks()
        let monitor = world.makeMonitor()
        let pid = world.launch("claude")
        world.claudeSessionFile(pid: pid, sessionId: "s-1", status: "busy", statusUpdatedAt: world.clock - 30,
                                name: "billing-migration", cwd: "/Users/me/code/billing")
        world.hookEvent("s-1", "UserPromptSubmit", at: world.clock - 30)
        world.hookEvent("s-1", "PreToolUse", at: world.clock - 5, extra: #","tool":"Bash""#)
        monitor.refresh(now: world.clock)

        #expect(monitor.sessions.count == 1)
        let s = monitor.sessions[0]
        #expect(s.id == "claude:s-1")
        #expect(s.title == "billing-migration")
        #expect(s.displayTitle == "billing-migration")
        #expect(s.cwd == "/Users/me/code/billing")
        #expect(s.pid == pid)
        #expect(s.state == .working)
        #expect(s.lastTool == "Bash")
        #expect(s.turnStartedAt == world.clock - 30)
        #expect(monitor.agents == ["claude": 1])
        #expect(monitor.claudeWorking == 1)
        #expect(monitor.isAnyActive)
    }

    @Test func sessionsFileWorksWithoutHooks() {
        let monitor = world.makeMonitor()
        let busy = world.launch("claude")
        let idle = world.launch("claude")
        world.claudeSessionFile(pid: busy, sessionId: "a", status: "busy")
        world.claudeSessionFile(pid: idle, sessionId: "b", status: "idle", name: nil, cwd: "/Users/me/code/docs")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["claude:a", "claude:b"])
        #expect(monitor.sessions.map(\.state) == [.working, .idle])
        #expect(monitor.sessions[1].displayTitle == "docs")
        #expect(monitor.claudeWorking == 1)
    }

    @Test func deadPidsAndKeyFilesAreIgnored() throws {
        let monitor = world.makeMonitor()
        let live = world.launch("claude")
        world.claudeSessionFile(pid: live, sessionId: "live", status: "busy")
        world.claudeSessionFile(pid: 4242, sessionId: "dead", status: "busy") // pid not running
        try Data("secret".utf8).write(to: world.claudeSessionsDir.appendingPathComponent("\(live).abc.key"))
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["claude:live"])
    }

    @Test func aSessionsFileWhosePidWasReusedIsIgnored() throws {
        // `procStart` as Claude Code writes it (`ps` lstart, UTC here); a live process started at `started`.
        let started = Date(timeIntervalSince1970: 1_796_422_118) // Fri Dec  4 22:08:38 2026 UTC
        func write(_ pid: Int, _ id: String, procStart: Any?) throws {
            var object: [String: Any] = ["pid": pid, "sessionId": id, "status": "busy", "statusUpdatedAt": 1_796_422_120_000]
            if let procStart { object["procStart"] = procStart }
            try FileManager.default.createDirectory(at: world.claudeSessionsDir, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: world.claudeSessionsDir.appendingPathComponent("\(pid).json"))
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        try write(101, "same", procStart: "Fri Dec  4 22:08:38 2026")
        try write(102, "within-tolerance", procStart: "Fri Dec  4 22:08:41 2026")
        try write(103, "local-time", procStart: local.string(from: started))
        try write(104, "reused", procStart: "Thu Dec  3 09:15:00 2026") // the process with this pid started later
        try write(105, "no-procStart", procStart: nil)
        try write(106, "unparsable", procStart: "yesterday")
        try write(107, "not-a-string", procStart: 42)
        try write(108, "unknown-start", procStart: "Thu Dec  3 09:15:00 2026")
        let source = ClaudeSessionSource(dir: world.claudeSessionsDir, isAlive: { _ in true },
                                         processStart: { $0 == 108 ? nil : started })
        #expect(source.read().keys.sorted() == ["local-time", "no-procStart", "not-a-string", "same", "unknown-start",
                                                "unparsable", "within-tolerance"])
    }

    @Test func processWithoutSessionsFileStaysAProcessSession() {
        world.installHooks()
        let monitor = world.makeMonitor()
        let old = world.launch("claude") // older Claude Code: no sessions file
        let new = world.launch("claude")
        world.claudeSessionFile(pid: new, sessionId: "n", status: "idle")
        world.busyMarker("h")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["process:\(old)", "claude:h", "claude:n"])
        #expect(monitor.sessions[0].state == .idle)
        #expect(monitor.agents == ["claude": 2])
    }

    @Test func hookOnlySessionsAreDroppedWhenEveryProcessIsAccountedFor() {
        world.installHooks()
        let monitor = world.makeMonitor()
        let pid = world.launch("claude")
        world.claudeSessionFile(pid: pid, sessionId: "live", status: "idle")
        world.busyMarker("killed") // a SIGKILLed session that never sent SessionEnd
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["claude:live"])
        #expect(!world.eventFileExists("killed"))
        #expect(!monitor.isAnyActive)
    }

    @Test func sessionEndRemovesTheSessionAndItsFile() {
        world.installHooks()
        let monitor = world.makeMonitor()
        world.launch("claude")
        world.busyMarker("s")
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.contains { $0.id == "claude:s" })
        world.hookEvent("s", "SessionEnd", extra: #","reason":"clear""#)
        monitor.refreshFiles(now: world.clock)
        #expect(!monitor.sessions.contains { $0.id == "claude:s" })
        #expect(!world.eventFileExists("s"))
    }

    @Test func aFileEventForANewSessionRescansProcessesInsteadOfClearing() {
        world.installHooks()
        let monitor = world.makeMonitor()
        monitor.refresh(now: world.clock) // no claude yet
        world.launch("claude")
        world.busyMarker("new")
        monitor.refreshFiles(now: world.clock) // FSEvents before the next poll
        #expect(monitor.sessions.contains { $0.id == "claude:new" && $0.state == .working })
        #expect(world.eventFileExists("new"))
    }

    @Test func eventReaderReturnsOnlyCompleteNewLinesAndRereadsReplacedFiles() throws {
        let reader = EventLogReader()
        let url = world.home.appendingPathComponent("log.jsonl")
        world.append(url, "a\nb\npart", modified: world.clock)
        #expect(reader.newLines(in: url) == ["a", "b"])
        world.append(url, "ial\n", modified: world.clock)
        #expect(reader.newLines(in: url) == ["partial"])
        #expect(reader.newLines(in: url).isEmpty)
        // Trimmed by the hook script (`tail` + `mv`): a new file, read from the start.
        let tmp = world.home.appendingPathComponent("log.tmp")
        try Data("b\npartial\nc\n".utf8).write(to: tmp)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        #expect(reader.newLines(in: url) == ["b", "partial", "c"])
    }

    @Test func notchOrderPutsNeedsYouFirstAndHidesIdle() {
        world.installHooks()
        let monitor = world.makeMonitor()
        world.launch("claude")
        world.hookEvent("a-working", "UserPromptSubmit", at: world.clock - 100)
        world.hookEvent("b-done", "Stop", at: world.clock - 10)
        world.hookEvent("c-waiting", "UserPromptSubmit", at: world.clock - 50)
        world.hookEvent("c-waiting", "PermissionRequest", at: world.clock - 5, extra: #","tool":"Bash""#)
        world.hookEvent("d-failed", "StopFailure", at: world.clock - 20)
        world.hookEvent("e-idle", "SessionStart", at: world.clock - 20)
        world.hookEvent("f-working", "UserPromptSubmit", at: world.clock - 200)
        monitor.refresh(now: world.clock)
        #expect(monitor.notchSessions.map(\.id) == ["claude:c-waiting", "claude:d-failed", "claude:f-working",
                                                     "claude:a-working", "claude:b-done"])
        #expect(monitor.needsYou.map(\.id) == ["claude:c-waiting"])
    }

    // MARK: Codex

    private func line(_ ts: String, _ type: String, _ payload: String) -> String {
        #"{"timestamp":"\#(ts)","type":"\#(type)","payload":\#(payload)}"#
    }

    private func iso(_ date: Date) -> String { date.formatted(.iso8601) }

    @Test func codexProcessIsMatchedToTheNewestRollout() {
        let monitor = world.makeMonitor()
        let pid = world.launch("codex")
        let id = "019d82d4-8e45-7271-b776-e9d7f32eca09"
        world.codexRollout("0000aaaa-0000-0000-0000-000000000000", lines: [
            line(iso(world.clock - 7200), "session_meta", #"{"id":"x","cwd":"/old"}"#),
        ], modified: world.clock - 7200)
        world.codexRollout(id, lines: [
            line(iso(world.clock - 120), "session_meta", #"{"id":"\#(id)","cwd":"/Users/me/code/docs-site","timestamp":"\#(iso(world.clock - 120))"}"#),
            line(iso(world.clock - 60), "event_msg", #"{"type":"task_started"}"#),
            line(iso(world.clock - 30), "response_item", #"{"type":"function_call","name":"shell"}"#),
        ])
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.count == 1)
        let s = monitor.sessions[0]
        #expect(s.id == "codex:\(id)")
        #expect(s.state == .working)
        #expect(s.cwd == "/Users/me/code/docs-site")
        #expect(s.displayTitle == "docs-site")
        #expect(s.lastTool == "shell")
        #expect(s.turnStartedAt == world.clock - 60)
        #expect(monitor.agents == ["codex": 1])
        _ = pid

        // Turn completes → done; nothing keeps the Mac awake.
        world.codexRollout(id, lines: [line(iso(world.clock + 5), "event_msg", #"{"type":"task_complete"}"#)])
        world.advance(10)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .done)
        #expect(!monitor.isAnyActive)
    }

    @Test func codexWithoutTurnMarkersIsWorkingWhileOpenAndUnmatchedProcessesStay() {
        let monitor = world.makeMonitor()
        let a = world.launch("codex")
        let b = world.launch("codex")
        world.codexRollout("11111111-2222-3333-4444-555555555555", lines: [
            line(iso(world.clock - 10), "response_item", #"{"type":"message"}"#),
        ])
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["process:\(b)", "codex:11111111-2222-3333-4444-555555555555"])
        #expect(monitor.sessions.allSatisfy { $0.state == .working })
        _ = a
    }

    @Test func codexPermissionHookMakesTheSessionNeedYouUntilTheNextLine() {
        let monitor = world.makeMonitor()
        world.launch("codex")
        let id = "11111111-2222-3333-4444-555555555555"
        world.codexRollout(id, lines: [
            line(iso(world.clock - 60), "event_msg", #"{"type":"task_started"}"#),
            line(iso(world.clock - 20), "response_item", #"{"type":"function_call","name":"shell"}"#),
        ])
        world.append(world.hooks.codexEventsDir.appendingPathComponent("\(id).jsonl"),
                     #"{"ts":\#(Int((world.clock - 10).timeIntervalSince1970)),"event":"PermissionRequest","tool":"Bash"}"# + "\n",
                     modified: world.clock)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .needsYou(.permission))
        #expect(monitor.sessions[0].lastTool == "Bash")

        world.codexRollout(id, lines: [line(iso(world.clock + 2), "response_item", #"{"type":"function_call_output"}"#)])
        world.advance(5)
        monitor.refreshFiles(now: world.clock)
        #expect(monitor.sessions[0].state == .working)
    }

    @Test func codexPermissionRequestInTheSameSecondAsTheToolCallNeedsYou() {
        let monitor = world.makeMonitor()
        world.launch("codex")
        let id = "11111111-2222-3333-4444-555555555555"
        let second = world.clock - 10 // whole second
        let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        world.codexRollout(id, lines: [
            line(iso(world.clock - 60), "event_msg", #"{"type":"task_started"}"#),
            line((second + 0.4).formatted(precise), "response_item", #"{"type":"function_call","name":"shell"}"#),
        ])
        // The hook fires 0.2 s later; `date +%s` writes the whole second.
        world.append(world.hooks.codexEventsDir.appendingPathComponent("\(id).jsonl"),
                     #"{"ts":\#(Int(second.timeIntervalSince1970)),"event":"PermissionRequest","tool":"Bash"}"# + "\n",
                     modified: world.clock)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .needsYou(.permission))
    }

    @Test func aRolloutMatchedAgainIsReadFromTheStart() {
        let monitor = world.makeMonitor()
        let pid = world.launch("codex")
        let id = "11111111-2222-3333-4444-555555555555"
        world.codexRollout(id, lines: [
            line(iso(world.clock - 120), "session_meta", #"{"id":"\#(id)","cwd":"/Users/me/code/docs-site"}"#),
            line(iso(world.clock - 60), "event_msg", #"{"type":"task_started"}"#),
            line(iso(world.clock - 30), "event_msg", #"{"type":"task_complete"}"#),
        ])
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .done)

        // Codex quits and a new one starts before it writes its own rollout: the old rollout is matched again.
        world.quit(pid)
        world.advance(5)
        monitor.refresh(now: world.clock)
        world.launch("codex")
        world.advance(5)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .done)
        #expect(monitor.sessions[0].cwd == "/Users/me/code/docs-site")
        #expect(!monitor.isAnyActive)
    }

    @Test func aSilentCodexTurnStopsKeepingTheMacAwakeAfterThreeHours() {
        let monitor = world.makeMonitor()
        world.launch("codex")
        let id = "11111111-2222-3333-4444-555555555555"
        world.codexRollout(id, lines: [line(iso(world.clock - 60), "event_msg", #"{"type":"task_started"}"#)])
        monitor.refresh(now: world.clock)
        #expect(monitor.isAnyActive)
        world.advance(HookSessionState.stuckAfter + 60)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .stuck)
        #expect(monitor.isAnyActive)
        world.advance(HookSessionState.staleAfter)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions[0].state == .idle)
        #expect(!monitor.isAnyActive)
    }

    @Test func codexRolloutLinesAreTicks() {
        let timeline = world.makeTimeline()
        let monitor = world.makeMonitor(timeline: timeline)
        world.launch("codex")
        let id = "11111111-2222-3333-4444-555555555555"
        let minuteStart = Date(timeIntervalSince1970: TimeInterval(ActivityTimeline.minute(world.clock) * 60))
        world.codexRollout(id, lines: (0..<5).map { line(iso(minuteStart + Double($0 * 2)), "response_item", "{}") })
        monitor.refresh(now: world.clock)
        #expect(timeline.buckets(for: "codex:\(id)", now: world.clock).last?.ticks == 5)
    }

    // MARK: Cursor

    @Test func cursorAcceptsBothTranscriptLayoutsAndTicksOnMtimeChange() {
        let timeline = world.makeTimeline()
        let monitor = world.makeMonitor(timeline: timeline)
        let uuid = "1eb5c9dd-af10-4f4b-9ea9-7a33a165e46b"
        world.cursorTranscript(uuid, modified: world.clock - 30)
        world.cursorTranscript("agent-old", modified: world.clock - 20)
        world.touch(world.cursorProjects.appendingPathComponent("proj/agent-transcripts/\(uuid)/subagents/x.jsonl"),
                    modified: world.clock)
        monitor.refresh(now: world.clock)
        #expect(monitor.sessions.map(\.id) == ["cursor:\(uuid)", "cursor:agent-old"])
        #expect(monitor.sessions.allSatisfy { $0.tool == "cursor" })
        #expect(timeline.buckets(for: "cursor:\(uuid)", now: world.clock).filter { $0.ticks > 0 }.count == 1)

        // Unchanged mtime: no new tick. Changed: one more.
        world.advance(4)
        monitor.refresh(now: world.clock)
        let ticks = { timeline.buckets(for: "cursor:\(uuid)", now: world.clock).reduce(0) { $0 + $1.ticks } }
        #expect(ticks() == 1)
        world.cursorTranscript(uuid, modified: world.clock)
        monitor.refreshFiles(now: world.clock)
        #expect(ticks() == 2)
    }

    @Test func cursorProjectFolderResolvesMangledNames() throws {
        let root = world.home.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Users/me.dev/agent-awake"), withIntermediateDirectories: true)
        #expect(CursorBridge.folder(forProject: "Users-me-dev-agent-awake", root: root) == root.appendingPathComponent("Users/me.dev/agent-awake").path)
        #expect(CursorBridge.folder(forProject: "Users-nobody-x", root: root) == nil)
    }
}
