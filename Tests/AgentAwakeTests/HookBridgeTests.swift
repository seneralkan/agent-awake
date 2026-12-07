import Foundation
import Testing
@testable import AgentAwake

/// Pins the hook script (run with `/bin/sh` and `HOME` = temp home) and the install / migrate / uninstall merge
/// into `~/.claude/settings.json` and `~/.codex/hooks.json`, all inside a temp home directory.
@MainActor
@Suite struct HookBridgeTests {
    let world = World()
    var hooks: HookBridge { world.hooks }

    private func json(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func settings() throws -> [String: Any] { try json(hooks.claudeSettings) }

    private func handlers(_ event: String, in url: URL? = nil) throws -> [[String: Any]] {
        let hooksDict = try json(url ?? hooks.claudeSettings)["hooks"] as? [String: Any] ?? [:]
        let entries = hooksDict[event] as? [[String: Any]] ?? []
        return entries.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    private func commands(_ event: String, in url: URL? = nil) throws -> [String] {
        try handlers(event, in: url).compactMap { $0["command"] as? String }
    }

    private func write(_ text: String, to url: URL) throws {
        world.touch(url, modified: world.clock)
        try Data(text.utf8).write(to: url)
    }

    /// Runs the installed hook script the way Claude Code does: JSON on stdin, `HOME` pointing at the temp home.
    @discardableResult
    private func runHook(_ json: String, args: [String] = []) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [hooks.hookScript.path] + args
        p.environment = ["HOME": world.home.path, "PATH": "/usr/bin:/bin"]
        let input = Pipe()
        p.standardInput = input
        try p.run()
        input.fileHandleForWriting.write(Data(json.utf8))
        try input.fileHandleForWriting.close()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func lines(_ id: String, dir: URL? = nil) -> [String] {
        let url = (dir ?? hooks.eventsDir).appendingPathComponent("\(id).jsonl")
        return ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func event(_ line: String) throws -> HookEvent { try #require(HookEvent(line: Substring(line))) }

    // MARK: Hook script

    @Test func scriptAppendsOneLinePerEvent() throws {
        world.installHooks()
        let before = Date().timeIntervalSince1970.rounded(.down)
        try runHook(#"{"session_id":"abc-123","cwd":"/Users/me/app","hook_event_name":"UserPromptSubmit","prompt":"SECRET prompt"}"#)
        try runHook(#"{"session_id":"abc-123","cwd":"/Users/me/app","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"rm SECRET","cwd":"/nested"}}"#)
        let written = lines("abc-123")
        #expect(written.count == 2)
        let first = try event(written[0])
        #expect(first.event == "UserPromptSubmit")
        #expect(first.cwd == "/Users/me/app")
        #expect(first.ts.timeIntervalSince1970 >= before)
        let second = try event(written[1])
        #expect(second == HookEvent(ts: second.ts, event: "PreToolUse", cwd: "/Users/me/app", tool: "Bash"))
        #expect(!written.joined().contains("SECRET"))
    }

    @Test func scriptRecordsOnlyTheAllowedFieldsPerEvent() throws {
        world.installHooks()
        try runHook(#"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt","message":"SECRET"}"#)
        try runHook(#"{"session_id":"s","hook_event_name":"StopFailure","error":"rate_limit","error_details":"SECRET"}"#)
        try runHook(#"{"session_id":"s","hook_event_name":"Stop","last_assistant_message":"SECRET"}"#)
        try runHook(#"{"session_id":"s","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}"#)
        try runHook(#"{"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"Write","tool_input":{"content":"SECRET"}}"#)
        let events = try lines("s").map(event)
        #expect(events.map(\.event) == ["Notification", "StopFailure", "Stop", "SessionEnd", "PermissionRequest"])
        #expect(events[0].type == "idle_prompt")
        #expect(events[1].error == "rate_limit")
        #expect(events[3].reason == "prompt_input_exit")
        #expect(events[4].tool == "Write")
        #expect(!lines("s").joined().contains("SECRET"))
    }

    @Test func scriptHandlesPrettyJSONAndEscapes() throws {
        world.installHooks()
        try runHook("{\n  \"session_id\": \"abc\",\n  \"cwd\": \"/Users/me/we\\\"ird\",\n  \"hook_event_name\": \"PostToolUse\",\n  \"tool_name\": \"Edit\"\n}")
        let written = lines("abc")
        #expect(written.count == 1)
        let parsed = try event(written[0]) // still valid JSON: the value is cut at the escape
        #expect(parsed.cwd == "/Users/me/we")
        #expect(parsed.tool == "Edit")
    }

    @Test func scriptIgnoresCursorAgentSessions() throws {
        world.installHooks()
        #expect(try runHook(#"{"session_id":"agent-9f2","hook_event_name":"PreToolUse"}"#) == 0)
        #expect(lines("agent-9f2").isEmpty)
    }

    @Test func scriptRejectsUnsafeOrMissingIds() throws {
        world.installHooks()
        try runHook(#"{"session_id":"../escape","hook_event_name":"Stop"}"#)
        try runHook(#"{"session_id":".hidden","hook_event_name":"Stop"}"#)
        try runHook(#"{"session_id":"","hook_event_name":"Stop"}"#)
        try runHook(#"{"session_id":"no-event"}"#)
        #expect(try runHook(#"{"other":"x"}"#) == 0)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: hooks.eventsDir.path)) ?? []
        #expect(contents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: hooks.supportDir.appendingPathComponent("escape.jsonl").path))
    }

    @Test func scriptWritesCodexEventsSeparately() throws {
        world.installHooks()
        try runHook(#"{"session_id":"thr_1","transcript_path":"/Users/me/.codex/sessions/rollout-x.jsonl","cwd":"/w","hook_event_name":"PermissionRequest","tool_name":"Bash"}"#,
                    args: ["codex"])
        #expect(lines("thr_1").isEmpty)
        let parsed = try event(try #require(lines("thr_1", dir: hooks.codexEventsDir).first))
        #expect(parsed.tool == "Bash")
        #expect(parsed.transcript == "/Users/me/.codex/sessions/rollout-x.jsonl")
    }

    @Test func scriptTrimsLargeFiles() throws {
        world.installHooks()
        let line = #"{"ts":1,"event":"PreToolUse","cwd":"/a/very/long/path/to/make/the/line/longer/than/usual","tool":"Bash"}"#
        let big = String(repeating: line + "\n", count: HookBridge.maxEventFileBytes / line.count + 10)
        world.append(hooks.eventsDir.appendingPathComponent("big.jsonl"), big, modified: world.clock)
        try runHook(#"{"session_id":"big","hook_event_name":"Stop"}"#)
        let kept = lines("big")
        #expect(kept.count == 500)
        #expect(try event(kept.last!).event == "Stop")
    }

    // MARK: Install / migrate / uninstall (Claude Code)

    @Test func installIntoAFreshHome() throws {
        #expect(!hooks.isInstalled())
        #expect(hooks.install() == nil)
        #expect(hooks.isInstalled())
        #expect(hooks.isCurrent())
        #expect(FileManager.default.isExecutableFile(atPath: hooks.hookScript.path))
        let command = "'\(hooks.hookScript.path)'"
        for (event, matcher) in HookBridge.claudeEvents {
            #expect(try commands(event) == [command])
            #expect(try handlers(event).first?["async"] as? Bool == true)
            let entry = (try settings()["hooks"] as? [String: Any])?[event] as? [[String: Any]]
            #expect(entry?.first?["matcher"] as? String == matcher)
        }
        #expect(!FileManager.default.fileExists(atPath: hooks.claudeSettings.appendingPathExtension("agentawake-backup").path))
    }

    @Test func installKeepsExistingSettingsAndBacksThemUp() throws {
        let existing = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        try write(existing, to: hooks.claudeSettings)

        #expect(hooks.install() == nil)
        #expect(try settings()["model"] as? String == "opus")
        #expect(try commands("Stop") == ["say done", "'\(hooks.hookScript.path)'"])
        let backup = hooks.claudeSettings.appendingPathExtension("agentawake-backup")
        #expect(try String(contentsOf: backup, encoding: .utf8) == existing)

        // A second install changes nothing, so the backup keeps the original.
        #expect(hooks.install() == nil)
        #expect(try String(contentsOf: backup, encoding: .utf8) == existing)
    }

    @Test func installMigratesV1Entries() throws {
        let script = hooks.hookScript.path
        let v1 = """
        {"hooks":{
          "UserPromptSubmit":[{"hooks":[{"type":"command","command":"'\(script)' busy"}]}],
          "PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"'\(script)' busy"},{"type":"command","command":"my-linter"}]}],
          "Stop":[{"hooks":[{"type":"command","command":"say done"}]},{"hooks":[{"type":"command","command":"'\(script)' idle"}]}],
          "SessionEnd":[{"hooks":[{"type":"command","command":"'\(script)' idle"}]}]
        }}
        """
        try write(v1, to: hooks.claudeSettings)
        try FileManager.default.createDirectory(at: hooks.supportDir, withIntermediateDirectories: true)
        try "#!/bin/sh\n# v1\n".write(to: hooks.hookScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hooks.hookScript.path)
        world.touch(hooks.busyDir.appendingPathComponent("old-marker"), modified: world.clock)

        #expect(hooks.isInstalled())
        #expect(!hooks.isCurrent())
        #expect(hooks.upgradeIfNeeded() == nil)
        #expect(hooks.isCurrent())
        let command = "'\(script)'"
        #expect(try commands("UserPromptSubmit") == [command])
        #expect(try commands("PreToolUse") == ["my-linter", command])
        #expect(try commands("Stop") == ["say done", command])
        #expect(try commands("SessionEnd") == [command])
        #expect(try commands("PermissionRequest") == [command])
        #expect(try String(contentsOf: hooks.hookScript, encoding: .utf8) == HookBridge.script)
        #expect(!FileManager.default.fileExists(atPath: hooks.busyDir.path))
        let backup = try String(contentsOf: hooks.claudeSettings.appendingPathExtension("agentawake-backup"), encoding: .utf8)
        #expect(backup == v1)
    }

    @Test func upgradeDoesNothingWithoutOurHooks() throws {
        try write(#"{"model":"opus"}"#, to: hooks.claudeSettings)
        #expect(hooks.upgradeIfNeeded() == nil)
        #expect(!hooks.isInstalled())
        #expect(try String(contentsOf: hooks.claudeSettings, encoding: .utf8) == #"{"model":"opus"}"#)
    }

    @Test func installIsIdempotent() throws {
        #expect(hooks.install() == nil)
        let first = try Data(contentsOf: hooks.claudeSettings)
        #expect(hooks.install() == nil)
        #expect(try Data(contentsOf: hooks.claudeSettings) == first)
        #expect(try commands("PreToolUse").count == 1)
        #expect(try commands("Stop").count == 1)
    }

    @Test func installRefusesNonObjectSettings() throws {
        try write("[1,2]", to: hooks.claudeSettings)
        #expect(hooks.install() == "~/.claude/settings.json is not a JSON object")
        #expect(try String(contentsOf: hooks.claudeSettings, encoding: .utf8) == "[1,2]")
    }

    @Test func uninstallRemovesOnlyOurEntries() throws {
        let existing = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        try write(existing, to: hooks.claudeSettings)
        #expect(hooks.install() == nil)
        world.hookEvent("s1", "UserPromptSubmit")

        #expect(hooks.uninstall() == nil)
        #expect(!hooks.isInstalled())
        #expect(!FileManager.default.fileExists(atPath: hooks.hookScript.path))
        #expect(!world.eventFileExists("s1"))
        #expect(try settings()["model"] as? String == "opus")
        #expect(try commands("Stop") == ["say done"])
        let remaining = try settings()["hooks"] as? [String: Any]
        #expect(remaining?.keys.sorted() == ["Stop"])
    }

    @Test func otherScriptsNamedClaudeHookAreNotOurs() throws {
        let existing = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/bin/claude-hook.sh done"}]}]}}"#
        try write(existing, to: hooks.claudeSettings)
        // Our script exists (the Codex hook uses it), but AgentAwake's Claude hooks were never installed.
        #expect(hooks.installCodexHook() == nil)
        #expect(!hooks.isInstalled())
        #expect(hooks.upgradeIfNeeded() == nil)
        #expect(try String(contentsOf: hooks.claudeSettings, encoding: .utf8) == existing)

        #expect(hooks.install() == nil)
        #expect(try commands("Stop") == ["~/bin/claude-hook.sh done", "'\(hooks.hookScript.path)'"])
        #expect(hooks.uninstall() == nil)
        #expect(try commands("Stop") == ["~/bin/claude-hook.sh done"])
    }

    @Test func installRefusesHookShapesItCannotMergeWithoutLoss() throws {
        for existing in [#"{"hooks":{"Stop":{"hooks":[{"type":"command","command":"say done"}]}}}"#,
                         #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]},"note"]}}"#,
                         #"{"hooks":[{"type":"command","command":"say done"}]}"#] {
            try write(existing, to: hooks.claudeSettings)
            #expect(hooks.install() != nil)
            #expect(try String(contentsOf: hooks.claudeSettings, encoding: .utf8) == existing)
        }
    }

    @Test func installWritesThroughASymlinkedSettingsFile() throws {
        let fm = FileManager.default
        let real = world.home.appendingPathComponent("dotfiles/claude-settings.json")
        try write(#"{"model":"opus"}"#, to: real)
        try fm.createDirectory(at: hooks.claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: hooks.claudeSettings, withDestinationURL: real)

        #expect(hooks.install() == nil)
        #expect(try fm.destinationOfSymbolicLink(atPath: hooks.claudeSettings.path) == real.path)
        #expect(try commands("Stop", in: real) == ["'\(hooks.hookScript.path)'"])
        let backup = hooks.claudeSettings.appendingPathExtension("agentawake-backup")
        #expect((try? fm.destinationOfSymbolicLink(atPath: backup.path)) == nil) // a copy, not a link to the new file
        #expect(try String(contentsOf: backup, encoding: .utf8) == #"{"model":"opus"}"#)
    }

    @Test func uninstallDropsAnEmptyHooksKey() throws {
        #expect(hooks.install() == nil)
        #expect(hooks.uninstall() == nil)
        #expect(try settings()["hooks"] == nil)
    }

    @Test func uninstallWithoutSettingsIsANoOp() {
        #expect(hooks.uninstall() == nil)
        #expect(!FileManager.default.fileExists(atPath: hooks.claudeSettings.path))
    }

    // MARK: Codex (opt-in)

    @Test func codexHookInstallsAndUninstallsAlongsideUserHooks() throws {
        let existing = #"{"hooks":{"PermissionRequest":[{"matcher":"Bash","hooks":[{"type":"command","command":"check.py"}]}]}}"#
        try write(existing, to: hooks.codexHooks)
        #expect(!hooks.isCodexHookInstalled())

        #expect(hooks.installCodexHook() == nil)
        #expect(hooks.isCodexHookInstalled())
        #expect(try commands("PermissionRequest", in: hooks.codexHooks) == ["check.py", "'\(hooks.hookScript.path)' codex"])
        #expect(try handlers("PermissionRequest", in: hooks.codexHooks).last?["async"] as? Bool == true)
        #expect(!hooks.isInstalled()) // Claude's settings are untouched
        #expect(!FileManager.default.fileExists(atPath: hooks.claudeSettings.path))

        // Removing Claude's hooks keeps the script while Codex still uses it.
        #expect(hooks.install() == nil)
        #expect(hooks.uninstall() == nil)
        #expect(FileManager.default.fileExists(atPath: hooks.hookScript.path))

        #expect(hooks.uninstallCodexHook() == nil)
        #expect(!hooks.isCodexHookInstalled())
        #expect(try commands("PermissionRequest", in: hooks.codexHooks) == ["check.py"])
        #expect(!FileManager.default.fileExists(atPath: hooks.hookScript.path))
    }

    @Test func monitorTogglesTheCodexHook() throws {
        let monitor = world.makeMonitor()
        #expect(monitor.setCodexHook(true) == nil)
        #expect(monitor.codexHookInstalled)
        #expect(monitor.setCodexHook(false) == nil)
        #expect(!monitor.codexHookInstalled)
    }
}
