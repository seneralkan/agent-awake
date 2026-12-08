import Foundation

/// Detects Cursor (and Cursor-compatible) agent turns from local session files. The desktop app also ships as
/// "Grok Build" with the same `~/.cursor` paths; the tool label stays `cursor`.
///
/// In-IDE Cursor agents don't show up as a `claude`-style process name: cloud workers
/// exec a versioned `node` under `…/cursor-agent/versions/…`, and the chat agent often
/// runs inside the app with only transcript / store files updating while a turn is live.
struct CursorBridge: Sendable {
    static let live = CursorBridge(projectsRoot: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cursor/projects", isDirectory: true))

    /// `~/.cursor/projects`.
    let projectsRoot: URL

    /// A session file not touched within this window is treated as idle.
    /// Long model pauses still refresh the store WAL often enough to stay under this.
    static let freshWithin: TimeInterval = 90

    /// One agent session with a fresh file.
    struct Live: Equatable, Sendable {
        /// Newest fresh file modification time.
        var modified: Date
        /// The project folder name under `~/.cursor/projects` (the workspace path with `-` for separators).
        var project: String
    }

    /// Distinct Cursor agent sessions that look busy right now, with the newest fresh file time of each.
    func liveSessions(now: Date = Date()) -> [String: Live] {
        let fm = FileManager.default
        guard let projects = try? fm.contentsOfDirectory(
            at: projectsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        var ids: [String: Live] = [:]
        let cutoff = now.addingTimeInterval(-Self.freshWithin)

        for project in projects {
            let name = project.lastPathComponent
            Self.collectTranscripts(in: project.appendingPathComponent("agent-transcripts", isDirectory: true),
                                    project: name, cutoff: cutoff, into: &ids)
            Self.collectStoreAgents(in: project.appendingPathComponent("sdk-agent-store", isDirectory: true),
                                    project: name, cutoff: cutoff, into: &ids)
        }
        return ids
    }

    /// Both transcript layouts: `agent-<uuid>/agent-<uuid>.jsonl` (older) and `<uuid>/<uuid>.jsonl`.
    /// `subagents/` and `compaction/` inside a session folder are ignored.
    static func isTranscriptID(_ id: String) -> Bool {
        id.hasPrefix("agent-") || UUID(uuidString: id) != nil
    }

    private static func collectTranscripts(in dir: URL, project: String, cutoff: Date, into ids: inout [String: Live]) {
        let fm = FileManager.default
        guard let sessions = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }

        for sessionDir in sessions {
            let id = sessionDir.lastPathComponent
            guard isTranscriptID(id) else { continue }
            let marker = sessionDir.appendingPathComponent("\(id).jsonl")
            if let modified = freshDate(marker, cutoff: cutoff) { record(id, modified, project, into: &ids) }
        }
    }

    private static func collectStoreAgents(in dir: URL, project: String, cutoff: Date, into ids: inout [String: Live]) {
        let fm = FileManager.default
        guard let stores = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }

        for store in stores {
            let agentsDir = store.appendingPathComponent("agents", isDirectory: true)
            guard let agents = try? fm.contentsOfDirectory(
                at: agentsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { continue }

            for agent in agents {
                let id = agent.lastPathComponent
                guard id.hasPrefix("agent-") else { continue }
                // WAL is rewritten while a turn streams; the main db mtime can lag.
                for file in ["store.db-wal", "store.db"] {
                    if let modified = freshDate(agent.appendingPathComponent(file), cutoff: cutoff) {
                        record(id, modified, project, into: &ids)
                    }
                }
            }
        }
    }

    /// The file's modification date if it is at or after `cutoff`.
    private static func freshDate(_ url: URL, cutoff: Date) -> Date? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate, modified >= cutoff else { return nil }
        return modified
    }

    private static func record(_ id: String, _ modified: Date, _ project: String, into ids: inout [String: Live]) {
        if let known = ids[id], known.modified >= modified { return }
        ids[id] = Live(modified: modified, project: project)
    }

    /// Best-effort workspace folder for a project folder name: Cursor names it after the workspace path with every
    /// non-alphanumeric character as `-` (`/Users/me/my.app` → `Users-me-my-app`). Walks down from `root`, matching
    /// directory entries by that same mangling. `nil` if no existing folder matches.
    static func folder(forProject name: String, root: URL = URL(fileURLWithPath: "/")) -> String? {
        let fm = FileManager.default
        var dir = root
        var pending = ""
        for part in name.split(separator: "-", omittingEmptySubsequences: false) {
            pending = pending.isEmpty ? String(part) : pending + "-" + part
            let entries = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            if let match = entries.first(where: { mangle($0) == pending }) {
                dir.appendPathComponent(match, isDirectory: true)
                pending = ""
            }
        }
        return pending.isEmpty && dir != root ? dir.path : nil
    }

    private static func mangle(_ name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }
}
