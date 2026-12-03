import Foundation

/// Detects Cursor (and Cursor-compatible) agent turns from local session files.
///
/// In-IDE Cursor agents don't show up as a `claude`-style process name: cloud workers
/// exec a versioned `node` under `…/cursor-agent/versions/…`, and the chat agent often
/// runs inside the app with only transcript / store files updating while a turn is live.
enum CursorBridge {
    /// A session file not touched within this window is treated as idle.
    /// Long model pauses still refresh the store WAL often enough to stay under this.
    static let freshWithin: TimeInterval = 90

    private static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/projects", isDirectory: true)
    }

    /// Distinct Cursor agent sessions that look busy right now.
    static func workingSessions() -> Int {
        let fm = FileManager.default
        guard let projects = try? fm.contentsOfDirectory(
            at: projectsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var ids = Set<String>()
        let cutoff = Date().addingTimeInterval(-freshWithin)

        for project in projects {
            collectTranscripts(in: project.appendingPathComponent("agent-transcripts", isDirectory: true),
                               cutoff: cutoff, into: &ids)
            collectStoreAgents(in: project.appendingPathComponent("sdk-agent-store", isDirectory: true),
                               cutoff: cutoff, into: &ids)
        }
        return ids.count
    }

    private static func collectTranscripts(in dir: URL, cutoff: Date, into ids: inout Set<String>) {
        let fm = FileManager.default
        guard let sessions = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }

        for sessionDir in sessions {
            let id = sessionDir.lastPathComponent
            guard id.hasPrefix("agent-") else { continue }
            let marker = sessionDir.appendingPathComponent("\(id).jsonl")
            if isFresh(marker, cutoff: cutoff) { ids.insert(id) }
        }
    }

    private static func collectStoreAgents(in dir: URL, cutoff: Date, into ids: inout Set<String>) {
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
                if isFresh(agent.appendingPathComponent("store.db-wal"), cutoff: cutoff)
                    || isFresh(agent.appendingPathComponent("store.db"), cutoff: cutoff) {
                    ids.insert(id)
                }
            }
        }
    }

    private static func isFresh(_ url: URL, cutoff: Date) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate else { return false }
        return modified >= cutoff
    }
}
