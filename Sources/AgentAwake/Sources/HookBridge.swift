import Foundation

/// Claude Code (and, opt-in, Codex) hooks: one tiny shell script that appends a JSON line per hook event to
/// `events/<session_id>.jsonl`, plus installing it into `~/.claude/settings.json` / `~/.codex/hooks.json`.
///
/// v1 hooks wrote `busy/<session_id>` markers (`claude-hook.sh busy|idle`). The v2 script keeps the file name,
/// ignores the old arguments and reads the event name from stdin, so v1 entries keep working until `install()`
/// (or `upgradeIfNeeded()`) migrates them.
struct HookBridge: Sendable {
    static let live = HookBridge(home: FileManager.default.homeDirectoryForCurrentUser)

    let supportDir: URL
    /// `events/<session_id>.jsonl` for Claude Code sessions.
    let eventsDir: URL
    /// `events/codex/<session_id>.jsonl` for Codex sessions (only with the opt-in Codex hook).
    let codexEventsDir: URL
    /// v1 marker folder; removed on install.
    let busyDir: URL
    let hookScript: URL
    let claudeSettings: URL
    let codexHooks: URL

    /// All paths derive from `home`, so tests can point the bridge (and the hook script, which uses `$HOME`) at a temp dir.
    init(home: URL) {
        supportDir = home.appendingPathComponent("Library/Application Support/AgentAwake")
        eventsDir = supportDir.appendingPathComponent("events", isDirectory: true)
        codexEventsDir = eventsDir.appendingPathComponent("codex", isDirectory: true)
        busyDir = supportDir.appendingPathComponent("busy")
        hookScript = supportDir.appendingPathComponent("claude-hook.sh")
        claudeSettings = home.appendingPathComponent(".claude/settings.json")
        codexHooks = home.appendingPathComponent(".codex/hooks.json")
    }

    /// Event files past this size are trimmed to their newest lines by the script.
    static let maxEventFileBytes = 256 * 1024

    /// POSIX sh + sed, no jq. Only the time, event name, folder, tool name, notification type and error/end reason
    /// are recorded; never the prompt, the tool input or output, or the assistant's message.
    static let script = #"""
    #!/bin/sh
    # AgentAwake hook v2 for Claude Code (and Codex with the argument "codex"). Hook JSON arrives on stdin.
    # Appends one line per event to ~/Library/Application Support/AgentAwake/events/[codex/]<session_id>.jsonl
    # with the time, event, folder, tool name, notification type and error/end reason. Never the prompt,
    # the tool input or output, or the assistant's message.
    dir="$HOME/Library/Application Support/AgentAwake/events"
    [ "$1" = codex ] && dir="$dir/codex"
    json=$(tr -d '\n\r')
    # The first "key": "value" pair (top-level fields come before tool_input), up to a quote or backslash.
    field() {
      printf '%s' "$json" | sed -n 's/"'"$1"'"[[:space:]]*:[[:space:]]*"\([^"\\]*\).*/\
    \1/; s/.*\n//p'
    }
    id=$(field session_id)
    case "$id" in ""|*/*|.*|agent-*) exit 0 ;; esac
    event=$(field hook_event_name)
    [ -n "$event" ] || exit 0
    line="{\"ts\":$(date +%s),\"event\":\"$event\""
    add() { [ -n "$2" ] && line="$line,\"$1\":\"$2\""; }
    add cwd "$(field cwd)"
    case "$event" in
      PreToolUse|PostToolUse|PostToolUseFailure|PermissionRequest) add tool "$(field tool_name)" ;;
      Notification) add type "$(field notification_type)" ;;
      StopFailure) add error "$(field error)" ;;
      SessionEnd) add reason "$(field reason)" ;;
    esac
    [ "$1" = codex ] && add transcript "$(field transcript_path)"
    mkdir -p "$dir" || exit 0
    file="$dir/$id.jsonl"
    printf '%s}\n' "$line" >> "$file"
    size=$(wc -c < "$file")
    if [ $size -gt 262144 ]; then
      tail -n 500 "$file" > "$file.tmp" && mv "$file.tmp" "$file"
    fi
    exit 0

    """#

    /// Claude Code hook events AgentAwake listens to, all `"async": true`. Tool events get matcher `*`.
    static let claudeEvents: [(event: String, matcher: String?)] = [
        ("SessionStart", nil),
        ("UserPromptSubmit", nil),
        ("PreToolUse", "*"),
        ("PostToolUse", "*"),
        ("PostToolUseFailure", "*"),
        ("PermissionRequest", "*"),
        ("Notification", nil),
        ("Stop", nil),
        ("StopFailure", nil),
        ("SessionEnd", nil),
    ]

    /// The opt-in Codex hook: needs-you only (Codex rollouts record no approvals).
    static let codexEvents: [(event: String, matcher: String?)] = [("PermissionRequest", "*")]

    var claudeCommand: String { "'\(hookScript.path)'" }
    var codexCommand: String { "'\(hookScript.path)' codex" }

    /// Commands containing this are ours (v1 and v2). The folder is part of it, so a user's own `claude-hook.sh`
    /// is never touched.
    private var marker: String { "AgentAwake/\(hookScript.lastPathComponent)" }
    private var claudeFile: HookSettingsFile { HookSettingsFile(url: claudeSettings, marker: marker, displayName: "~/.claude/settings.json") }
    private var codexFile: HookSettingsFile { HookSettingsFile(url: codexHooks, marker: marker, displayName: "~/.codex/hooks.json") }

    // MARK: Claude Code

    /// True when AgentAwake's hook (v1 or v2) is in `~/.claude/settings.json` and the script exists.
    func isInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: hookScript.path) && claudeFile.containsOurs()
    }

    /// True when the installed hooks are exactly the current set and the script is current.
    func isCurrent() -> Bool {
        guard isInstalled(), (try? String(contentsOf: hookScript, encoding: .utf8)) == Self.script else { return false }
        return claudeFile.isMerged(Self.entries(Self.claudeEvents, command: claudeCommand))
    }

    /// Migrates v1 (or outdated) hooks to the current set. Does nothing unless AgentAwake's hooks are installed.
    /// Returns an error message on failure.
    @discardableResult
    func upgradeIfNeeded() -> String? {
        guard isInstalled(), !isCurrent() else { return nil }
        return install()
    }

    /// Writes the hook script and merges the hook entries into `~/.claude/settings.json`, replacing any older
    /// AgentAwake entries and keeping everything else (a backup is saved next to it whenever it changes).
    /// Idempotent. Returns an error message on failure.
    func install() -> String? {
        do {
            try writeScript()
            try? FileManager.default.removeItem(at: busyDir)
            return claudeFile.merge(Self.entries(Self.claudeEvents, command: claudeCommand))
        } catch {
            return error.localizedDescription
        }
    }

    /// Removes AgentAwake's entries from `~/.claude/settings.json` (leaving everything else), the event files,
    /// and the script unless the Codex hook still uses it. Returns an error message on failure.
    func uninstall() -> String? {
        if let error = claudeFile.removeOurs() { return error }
        if !codexFile.containsOurs() { try? FileManager.default.removeItem(at: hookScript) }
        clearAll()
        return nil
    }

    /// Drops every Claude event file (and v1 markers). Used when no `claude` process runs: anything left is from
    /// a crashed or killed session.
    func clearAll() {
        let fm = FileManager.default
        try? fm.removeItem(at: busyDir)
        for file in Self.eventFiles(in: eventsDir) { try? fm.removeItem(at: file) }
    }

    // MARK: Codex (opt-in)

    func isCodexHookInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: hookScript.path) && codexFile.containsOurs()
    }

    /// Adds the `PermissionRequest` hook to `~/.codex/hooks.json` so Codex sessions can show "needs you".
    /// Codex asks the user to review and trust a new user-level hook once before it runs.
    func installCodexHook() -> String? {
        do {
            try writeScript()
            return codexFile.merge(Self.entries(Self.codexEvents, command: codexCommand))
        } catch {
            return error.localizedDescription
        }
    }

    func uninstallCodexHook() -> String? {
        if let error = codexFile.removeOurs() { return error }
        if !claudeFile.containsOurs() { try? FileManager.default.removeItem(at: hookScript) }
        try? FileManager.default.removeItem(at: codexEventsDir)
        return nil
    }

    // MARK: Event files

    /// `*.jsonl` files directly in `dir`.
    static func eventFiles(in dir: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: Helpers

    private func writeScript() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if (try? String(contentsOf: hookScript, encoding: .utf8)) != Self.script {
            try Self.script.write(to: hookScript, atomically: true, encoding: .utf8)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookScript.path)
    }

    private static func entries(_ events: [(event: String, matcher: String?)], command: String) -> [(event: String, entry: [String: Any])] {
        events.map { event, matcher in
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command, "async": true]]]
            if let matcher { entry["matcher"] = matcher }
            return (event, entry)
        }
    }
}

/// One line of an event file, as the hook script writes it.
struct HookEvent: Equatable, Sendable {
    var ts: Date
    var event: String
    var cwd: String?
    var tool: String?
    /// `Notification`'s `notification_type`.
    var type: String?
    /// `StopFailure`'s `error`.
    var error: String?
    /// `SessionEnd`'s `reason`.
    var reason: String?
    /// Codex only: the rollout file the session writes to.
    var transcript: String?

    /// Parses one line; `nil` for anything malformed (a half-written line, a truncated file).
    init?(line: Substring) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let ts = object["ts"] as? Double, let event = object["event"] as? String, !event.isEmpty else { return nil }
        self.init(ts: Date(timeIntervalSince1970: ts), event: event, cwd: object["cwd"] as? String,
                  tool: object["tool"] as? String, type: object["type"] as? String,
                  error: object["error"] as? String, reason: object["reason"] as? String,
                  transcript: object["transcript"] as? String)
    }

    init(ts: Date, event: String, cwd: String? = nil, tool: String? = nil, type: String? = nil,
         error: String? = nil, reason: String? = nil, transcript: String? = nil) {
        self.ts = ts; self.event = event; self.cwd = cwd; self.tool = tool; self.type = type
        self.error = error; self.reason = reason; self.transcript = transcript
    }
}

/// A JSON settings file holding Claude-style hooks:
/// `{"hooks": {"<Event>": [{"matcher": "*", "hooks": [{"type": "command", "command": "…"}]}]}}`.
/// AgentAwake's hooks are recognized by `marker` (the script's file name) in their command.
struct HookSettingsFile {
    let url: URL
    let marker: String
    /// For error messages (`~/.claude/settings.json`).
    let displayName: String

    static let backupExtension = "agentawake-backup"

    /// True when one of the file's hook commands is ours.
    func containsOurs() -> Bool {
        guard let settings = try? read(), let hooks = settings["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { value in
            (value as? [[String: Any]] ?? []).contains { entry in
                (entry["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(marker) == true }
            }
        }
    }

    /// True when merging `wanted` would change nothing.
    func isMerged(_ wanted: [(event: String, entry: [String: Any])]) -> Bool {
        guard let settings = try? read(), let merged = try? merged(settings, wanted) else { return false }
        return NSDictionary(dictionary: merged).isEqual(to: settings)
    }

    /// Replaces AgentAwake's entries with `wanted`, keeping everything else. Writes (after backing up the old file)
    /// only when something changes. Returns an error message on failure.
    func merge(_ wanted: [(event: String, entry: [String: Any])]) -> String? {
        do {
            let settings = try read()
            try write(try merged(settings, wanted), replacing: settings)
            return nil
        } catch let error as SettingsError {
            return error.message
        } catch {
            return error.localizedDescription
        }
    }

    /// Removes AgentAwake's hooks (and entries and events left empty), keeping everything else.
    func removeOurs() -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let settings = try read()
            try write(try merged(settings, []), replacing: settings)
            return nil
        } catch let error as SettingsError {
            return error.message
        } catch {
            return error.localizedDescription
        }
    }

    private struct SettingsError: Error { var message: String }

    /// The file as a JSON object; a missing file is an empty object.
    private func read() throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SettingsError(message: "\(displayName) is not a JSON object")
        }
        return parsed
    }

    /// Throws instead of replacing a `hooks` value it can't read as `{event: [{…}]}`, so nothing of the user's is lost.
    private func merged(_ settings: [String: Any], _ wanted: [(event: String, entry: [String: Any])]) throws -> [String: Any] {
        var settings = settings
        guard settings["hooks"] == nil || settings["hooks"] is NSNull || settings["hooks"] is [String: Any] else {
            throw SettingsError(message: "\(displayName): \"hooks\" is not a JSON object")
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for (event, _) in wanted where hooks[event] != nil && !(hooks[event] is NSNull) && !(hooks[event] is [[String: Any]]) {
            throw SettingsError(message: "\(displayName): \"hooks.\(event)\" is not a list of objects")
        }
        for (event, value) in hooks {
            guard let entries = value as? [[String: Any]] else { continue }
            let kept: [[String: Any]] = entries.compactMap { entry in
                guard let list = entry["hooks"] as? [[String: Any]] else { return entry }
                let others = list.filter { ($0["command"] as? String)?.contains(marker) != true }
                if others.count == list.count { return entry }
                if others.isEmpty { return nil }
                var trimmed = entry
                trimmed["hooks"] = others
                return trimmed
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        for (event, entry) in wanted {
            hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [entry]
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }

    private func write(_ settings: [String: Any], replacing old: [String: Any]) throws {
        let fm = FileManager.default
        // A symlinked settings file (dotfiles) is written through: an atomic write to the link itself would replace
        // the link with a plain file, and copying the link would back up a link to the file we're about to change.
        let target = url.resolvingSymlinksInPath()
        let exists = fm.fileExists(atPath: target.path)
        if exists && NSDictionary(dictionary: settings).isEqual(to: old) { return }
        if !exists && settings.isEmpty { return }
        if exists {
            let backup = url.appendingPathExtension(Self.backupExtension)
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: target, to: backup)
        } else {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let out = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try out.write(to: target, options: .atomic)
    }
}
