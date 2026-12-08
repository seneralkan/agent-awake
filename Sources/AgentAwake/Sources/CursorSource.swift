import Foundation

/// Cursor agent sessions with a live turn, from transcript and store mtimes (see `CursorBridge`).
/// Each observed mtime change is an activity tick, stamped with the new mtime.
@MainActor
final class CursorSource {
    let bridge: CursorBridge
    /// Workspace folder resolver; injectable so tests don't walk the real file system.
    private let resolveFolder: (String) -> String?
    private var lastSeen: [String: Date] = [:]
    private var folders: [String: String?] = [:]
    private var pending: [ActivityEvent] = []

    init(bridge: CursorBridge, resolveFolder: @escaping (String) -> String? = { CursorBridge.folder(forProject: $0) }) {
        self.bridge = bridge
        self.resolveFolder = resolveFolder
    }

    func sessions(at now: Date) -> [AgentSession] {
        let live = bridge.liveSessions(now: now)
        for (id, session) in live where session.modified > (lastSeen[id] ?? .distantPast) {
            pending.append(ActivityEvent(sessionID: "cursor:\(id)", at: session.modified, kind: .tick))
        }
        lastSeen = live.mapValues(\.modified)
        return live.sorted { $0.key < $1.key }.map { id, session in
            AgentSession(id: "cursor:\(id)", tool: "cursor", cwd: folder(session.project), state: .working,
                         lastEvent: session.modified)
        }
    }

    /// Activity ticks collected since the last call.
    func takeEvents() -> [ActivityEvent] {
        defer { pending = [] }
        return pending
    }

    private func folder(_ project: String) -> String? {
        if let cached = folders[project] { return cached }
        let resolved = resolveFolder(project)
        folders[project] = resolved
        return resolved
    }
}
