import Darwin
import Foundation

/// Fallback detection by process: one session per running agent process (claude, codex, gemini, aider, opencode, …).
///
/// A process alone can't tell a working agent from an open, idle one, so a process session is `.working`
/// unless another source owns that tool's turns:
/// - `cursor-agent` processes are cloud workers that linger while idle; they are reported `.idle` and Cursor turns
///   come from `CursorSource`.
/// - `claude` processes are demoted to `.idle` by `AgentMonitor` while the Claude hooks are installed.
struct ProcessSource: AgentSource {
    static let defaultNames: Set<String> = ["claude", "codex", "gemini", "aider", "opencode", "cursor-agent"]
    /// Tools whose processes only mean "open"; their turns are detected by another source.
    static let livenessOnly: Set<String> = ["cursor-agent"]

    let table: ProcessTable
    /// Process names to look for (`processNames` in user defaults, else `defaultNames`). Read on every poll.
    let names: () -> Set<String>

    init(table: ProcessTable, defaults: UserDefaults) {
        self.table = table
        names = { defaults.stringArray(forKey: "processNames").map(Set.init) ?? Self.defaultNames }
    }

    func sessions(at now: Date) -> [AgentSession] {
        ProcessScanner.scan(names: names(), in: table).map { process in
            AgentSession(id: "process:\(process.pid)", tool: process.name,
                         state: Self.livenessOnly.contains(process.name) ? .idle : .working,
                         pid: process.pid)
        }
    }
}

/// Read access to the process table. Injectable so tests never depend on what is running on the machine.
struct ProcessTable: Sendable {
    var pids: @Sendable () -> [pid_t]
    var name: @Sendable (pid_t) -> String?
    var path: @Sendable (pid_t) -> String?

    static let live = ProcessTable(
        pids: {
            let capacity = Int(proc_listallpids(nil, 0)) + 64
            var pids = [pid_t](repeating: 0, count: capacity)
            let n = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
            return Array(pids.prefix(max(n, 0)))
        },
        name: { pid in
            var buf = [CChar](repeating: 0, count: 256)
            return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? Self.cString(buf) : nil
        },
        path: { pid in
            var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? Self.cString(buf) : nil
        }
    )

    /// A NUL-terminated C buffer as a string.
    private static func cString(_ buf: [CChar]) -> String {
        String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

enum ProcessScanner {
    /// Running processes whose exact name is in `names` (case-sensitive, so the "Claude" desktop app is not matched).
    ///
    /// Also resolves versioned installs from the executable path:
    /// - `…/<tool>/versions/<ver>` (Claude Code) → `<tool>`
    /// - `…/<tool>/versions/<ver>/node` (Cursor `cursor-agent`) → `<tool>`
    static func scan(names: Set<String>, in table: ProcessTable = .live) -> [(pid: pid_t, name: String)] {
        var result: [(pid: pid_t, name: String)] = []
        for pid in table.pids() where pid > 0 {
            guard var name = table.name(pid) else { continue }
            if !names.contains(name) {
                guard let path = table.path(pid),
                      let resolved = toolName(fromPath: path),
                      names.contains(resolved) else { continue }
                name = resolved
            }
            result.append((pid, name))
        }
        return result
    }

    /// Number of matching processes per tool name (see `scan`).
    static func count(names: Set<String>, in table: ProcessTable = .live) -> [String: Int] {
        scan(names: names, in: table).reduce(into: [:]) { $0[$1.name, default: 0] += 1 }
    }

    /// Derives the agent tool name from a versioned install path, or `nil` if it doesn't match.
    static func toolName(fromPath path: String) -> String? {
        let parts = path.split(separator: "/")
        // `…/<tool>/versions/<ver>`
        if parts.count >= 3, parts[parts.count - 2] == "versions" {
            return String(parts[parts.count - 3])
        }
        // `…/<tool>/versions/<ver>/node` (and similar helpers inside the version dir)
        if parts.count >= 4, parts[parts.count - 3] == "versions" {
            return String(parts[parts.count - 4])
        }
        return nil
    }
}
