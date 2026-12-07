import Darwin
import Foundation

/// One `~/.claude/sessions/<pid>.json` file (undocumented, Claude Code 2.1.334+; see phase-0-spike.md §3).
struct ClaudeSessionFile: Equatable, Sendable {
    var sessionId: String
    var pid: pid_t
    var cwd: String?
    var name: String?
    /// `busy` or `idle`; absent for a few seconds after a session starts.
    var status: String?
    var statusUpdatedAt: Date?
    var startedAt: Date?
    /// `cli`, `claude-vscode`, `t3-code`, …
    var entrypoint: String?
    var kind: String?
    /// The process start from `procStart` (`ps` lstart, `Fri Dec  4 22:08:38 2026`, no zone): read as UTC and as
    /// local time, since the zone isn't written. Empty when missing or unreadable.
    var procStart: [Date] = []

    /// `busy` → working, anything else → idle.
    var state: AgentState { status == "busy" ? .working : .idle }
}

/// Best-effort Claude Code session state, title and folder from `~/.claude/sessions/*.json`, with zero install.
/// Keyed by `sessionId` (the same id can come back under a new pid). Only files whose pid is alive count.
/// Never reads the sibling `*.key` files. Not a tick source: `updatedAt` only moves on status or name changes.
struct ClaudeSessionSource: Sendable {
    let dir: URL
    /// Whether a pid is alive. Live: `kill(pid, 0)`.
    var isAlive: @Sendable (pid_t) -> Bool
    /// When a live process started, or nil if unknown. Live: `proc_pidinfo` `pbi_start_tvsec`.
    var processStart: @Sendable (pid_t) -> Date?

    init(dir: URL, isAlive: @escaping @Sendable (pid_t) -> Bool = ClaudeSessionSource.processIsAlive,
         processStart: @escaping @Sendable (pid_t) -> Date? = ClaudeSessionSource.liveProcessStart) {
        self.dir = dir
        self.isAlive = isAlive
        self.processStart = processStart
    }

    /// `proc_pidinfo(PROC_PIDTBSDINFO)` → `pbi_start_tvsec`.
    @Sendable static func liveProcessStart(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
    }

    /// How far `procStart` (whole seconds) may be from the live process's start and still be the same process.
    static let procStartTolerance: TimeInterval = 5

    /// False when the file's `procStart` names a different process than the one now running under its pid (the
    /// session was killed and the pid reused). Missing or unreadable values on either side keep the file.
    func isSameProcess(_ session: ClaudeSessionFile) -> Bool {
        guard let start = processStart(session.pid), !session.procStart.isEmpty else { return true }
        return session.procStart.contains { abs($0.timeIntervalSince(start)) <= Self.procStartTolerance }
    }

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeSessionSource {
        ClaudeSessionSource(dir: home.appendingPathComponent(".claude/sessions", isDirectory: true))
    }

    @Sendable static func processIsAlive(_ pid: pid_t) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    /// Live sessions by `sessionId`. If two live files share a session id, the newer start wins.
    func read() -> [String: ClaudeSessionFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var sessions: [String: ClaudeSessionFile] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let session = Self.parse(data), isAlive(session.pid),
                  isSameProcess(session) else { continue }
            if let other = sessions[session.sessionId], (other.startedAt ?? .distantPast) > (session.startedAt ?? .distantPast) { continue }
            sessions[session.sessionId] = session
        }
        return sessions
    }

    /// Parses one file defensively; `nil` without a session id and pid.
    static func parse(_ data: Data) -> ClaudeSessionFile? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["sessionId"] as? String, !id.isEmpty,
              let pid = (object["pid"] as? NSNumber)?.int32Value else { return nil }
        func date(_ key: String) -> Date? {
            (object[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        }
        func string(_ key: String) -> String? {
            (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return ClaudeSessionFile(sessionId: id, pid: pid, cwd: string("cwd"), name: string("name"),
                                 status: string("status"), statusUpdatedAt: date("statusUpdatedAt") ?? date("updatedAt"),
                                 startedAt: date("startedAt"), entrypoint: string("entrypoint"), kind: string("kind"),
                                 procStart: string("procStart").map(parseProcStart) ?? [])
    }

    /// `Fri Dec  4 22:08:38 2026` as UTC and as local time (both when they differ); empty if unreadable.
    static func parseProcStart(_ text: String) -> [Date] {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var dates: [Date] = []
        for zone in [TimeZone(identifier: "UTC")!, TimeZone.current] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = zone
            formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
            if let date = formatter.date(from: collapsed), !dates.contains(date) { dates.append(date) }
        }
        return dates
    }
}
