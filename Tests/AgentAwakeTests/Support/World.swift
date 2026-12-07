import Foundation
@testable import AgentAwake

/// Records every power call; never runs `pmset` or reads the real battery.
final class FakePower: PowerSystem {
    var sleepDisabled = false
    var permission = true
    var setSucceeds = true
    var batteryStatus = BatteryStatus(onBattery: false, percent: 100)
    var installError: String?
    var lid: Bool? = false
    private(set) var setCalls: [Bool] = []

    func isSleepDisabled() -> Bool { sleepDisabled }
    func setSleepDisabled(_ disabled: Bool) -> Bool {
        setCalls.append(disabled)
        if setSucceeds { sleepDisabled = disabled }
        return setSucceeds
    }
    func hasPermission() -> Bool { permission }
    func installPermission() -> String? { installError }
    func battery() -> BatteryStatus { batteryStatus }
    func lidClosed() -> Bool? { lid }
}

/// A fake machine: temp home directory, fake process table, fake power, fake clock and private defaults.
/// Tests change the world, call `tick()`, and look at what the guard did.
@MainActor
final class World {
    let home: URL
    let power = FakePower()
    let defaults: UserDefaults
    var clock: Date
    private(set) var posts: [String] = []
    private var processes: [pid_t: (name: String, path: String?)] = [:]
    private var nextPid: pid_t = 1000

    init() {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentAwakeTests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // An absolute suite path keeps the plist inside the temp home instead of ~/Library/Preferences.
        defaults = UserDefaults(suiteName: home.appendingPathComponent("defaults").path)!
        defaults.set("en", forKey: "language")
        // Whole seconds, so file modification dates (1 s resolution on some file systems) compare exactly.
        clock = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    var hooks: HookBridge { HookBridge(home: home) }
    var cursorProjects: URL { home.appendingPathComponent(".cursor/projects", isDirectory: true) }
    var claudeSessionsDir: URL { home.appendingPathComponent(".claude/sessions", isDirectory: true) }
    var codexSessions: URL { home.appendingPathComponent(".codex/sessions", isDirectory: true) }
    var activityFile: URL { ActivityTimeline.liveStoreURL(home: home) }
    /// UTC, so day and hour buckets don't depend on the machine's time zone.
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    var processTable: ProcessTable {
        let world = UncheckedBox(self)
        return ProcessTable(
            pids: { MainActor.assumeIsolated { Array(world.value.processes.keys).sorted() } },
            name: { pid in MainActor.assumeIsolated { world.value.processes[pid]?.name } },
            path: { pid in MainActor.assumeIsolated { world.value.processes[pid]?.path } }
        )
    }

    var notifier: Notifier {
        let world = UncheckedBox(self)
        return Notifier(requestPermission: {}, post: { text in MainActor.assumeIsolated { world.value.posts.append(text) } })
    }

    func isAlive(_ pid: pid_t) -> Bool { processes[pid] != nil }

    func makeTimeline() -> ActivityTimeline {
        ActivityTimeline(storeURL: activityFile, calendar: calendar, now: { [unowned self] in clock })
    }

    func makeMonitor(timeline: ActivityTimeline? = nil) -> AgentMonitor {
        let world = UncheckedBox(self)
        return AgentMonitor(
            processes: ProcessSource(table: processTable, defaults: defaults),
            claudeHooks: ClaudeHookSource(bridge: hooks),
            claudeSessions: ClaudeSessionSource(dir: claudeSessionsDir, isAlive: { pid in MainActor.assumeIsolated { world.value.isAlive(pid) } },
                                                processStart: { _ in nil }),
            cursor: CursorSource(bridge: CursorBridge(projectsRoot: cursorProjects), resolveFolder: { _ in nil }),
            codex: CodexSource(sessionsRoot: codexSessions, hookEventsDir: hooks.codexEventsDir, calendar: calendar),
            timeline: timeline ?? makeTimeline(),
            now: { [unowned self] in clock })
    }

    func makeGuard() -> SleepGuard {
        SleepGuard(monitor: makeMonitor(), power: power, defaults: defaults, notifier: notifier,
                   now: { [unowned self] in clock })
    }

    // MARK: Changing the world

    @discardableResult
    func launch(_ name: String, path: String? = nil) -> pid_t {
        nextPid += 1
        processes[nextPid] = (name, path)
        return nextPid
    }

    func quit(_ pid: pid_t) { processes[pid] = nil }

    func advance(_ seconds: TimeInterval) { clock += seconds }

    func installHooks() {
        precondition(hooks.install() == nil)
    }

    /// Appends one hook event line, as the hook script writes it.
    func hookEvent(_ id: String, _ event: String, at: Date? = nil, extra: String = "") {
        let ts = Int((at ?? clock).timeIntervalSince1970)
        append(hooks.eventsDir.appendingPathComponent("\(id).jsonl"), #"{"ts":\#(ts),"event":"\#(event)"\#(extra)}"# + "\n",
               modified: at ?? clock)
    }

    /// A Claude session working on a prompt (v1's busy marker): a `UserPromptSubmit` event.
    func busyMarker(_ id: String, modified: Date? = nil) {
        hookEvent(id, "UserPromptSubmit", at: modified)
    }

    func eventFileExists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: hooks.eventsDir.appendingPathComponent("\(id).jsonl").path)
    }

    /// `~/.claude/sessions/<pid>.json` as Claude Code writes it.
    func claudeSessionFile(pid: pid_t, sessionId: String, status: String?, statusUpdatedAt: Date? = nil,
                           name: String? = "my-session", cwd: String = "/Users/me/code/app") {
        var object: [String: Any] = ["pid": pid, "sessionId": sessionId, "cwd": cwd, "kind": "interactive",
                                     "entrypoint": "cli", "startedAt": Int((clock - 600).timeIntervalSince1970 * 1000)]
        if let name { object["name"] = name }
        if let status {
            object["status"] = status
            object["statusUpdatedAt"] = Int((statusUpdatedAt ?? clock).timeIntervalSince1970 * 1000)
        }
        let url = claudeSessionsDir.appendingPathComponent("\(pid).json")
        try! FileManager.default.createDirectory(at: claudeSessionsDir, withIntermediateDirectories: true)
        try! JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    /// A Codex rollout file for today, with `lines` (raw JSON lines).
    @discardableResult
    func codexRollout(_ id: String, lines: [String], modified: Date? = nil) -> URL {
        let c = calendar.dateComponents([.year, .month, .day], from: clock)
        let dir = codexSessions.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
        let url = dir.appendingPathComponent("rollout-2026-12-04T10-00-00-\(id).jsonl")
        for line in lines { append(url, line + "\n", modified: modified ?? clock) }
        return url
    }

    func append(_ url: URL, _ text: String, modified: Date) {
        let fm = FileManager.default
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: Data()) }
        let handle = try! FileHandle(forWritingTo: url)
        try! handle.seekToEnd()
        try! handle.write(contentsOf: Data(text.utf8))
        try! handle.close()
        try! fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    func cursorTranscript(_ id: String, project: String = "proj", modified: Date? = nil) {
        touch(cursorProjects.appendingPathComponent("\(project)/agent-transcripts/\(id)/\(id).jsonl"),
              modified: modified ?? clock)
    }

    func cursorStore(_ id: String, file: String = "store.db-wal", project: String = "proj", modified: Date? = nil) {
        touch(cursorProjects.appendingPathComponent("\(project)/sdk-agent-store/store1/agents/\(id)/\(file)"),
              modified: modified ?? clock)
    }

    func touch(_ url: URL, modified: Date) {
        let fm = FileManager.default
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: Data()) }
        try! fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }
}

/// Lets `@Sendable` fakes reach the main-actor `World`; tests run on the main actor only.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
