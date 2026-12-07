import Foundation
import SQLite3

/// A usage source. Reads local files only (no network in v2.0). Returns `nil` when it has nothing or the format
/// changed, and the UI shows "—": no crash, no prompt.
@MainActor
protocol UsageProvider: AnyObject {
    var id: UsageProviderID { get }
    func snapshot(now: Date) -> UsageSnapshot?
}

/// Codex limits from the newest rollout's `token_count` event (`rate_limits.primary` 300 min, `secondary`
/// 10080 min, `used_percent`, `resets_at` epoch seconds, `plan_type`). Zero network.
@MainActor
final class CodexUsage: UsageProvider {
    let id = UsageProviderID.codex
    let sessionsRoot: URL
    /// Bytes read from the end of each rollout.
    nonisolated static let tailBytes = 512 * 1024
    private var cache: (file: String, modified: Date, snapshot: UsageSnapshot?)?

    init(sessionsRoot: URL) {
        self.sessionsRoot = sessionsRoot
    }

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CodexUsage {
        CodexUsage(sessionsRoot: home.appendingPathComponent(".codex/sessions", isDirectory: true))
    }

    func snapshot(now: Date) -> UsageSnapshot? {
        let files = newestRollouts(limit: 5)
        guard let newest = files.first else { return nil }
        if let cache, cache.file == newest.url.path, cache.modified == newest.modified { return cache.snapshot }
        var snapshot: UsageSnapshot?
        for file in files {
            if let found = Self.latestRateLimits(in: file.url) { snapshot = found; break }
        }
        cache = (newest.url.path, newest.modified, snapshot)
        return snapshot
    }

    /// The newest `token_count` with `rate_limits` in the tail of a rollout file.
    nonisolated static func latestRateLimits(in file: URL) -> UsageSnapshot? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            if let snapshot = parse(line: line) { return snapshot }
        }
        return nil
    }

    /// Parses one rollout line; `nil` unless it carries `rate_limits` with at least one window.
    nonisolated static func parse(line: Substring) -> UsageSnapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = object["payload"] as? [String: Any],
              let limits = payload["rate_limits"] as? [String: Any] else { return nil }
        if let limitID = limits["limit_id"] as? String, limitID != "codex" { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
            guard let window = limits[key] as? [String: Any],
                  let used = ((window["used_percent"] as? NSNumber)?.doubleValue).flatMap(UsageWindow.percent) else { return nil }
            let minutes = (window["window_minutes"] as? NSNumber)?.intValue ?? (key == "primary" ? 300 : 10080)
            let resets = UsageWindow.date((window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
            return UsageWindow(label: UsageWindow.label(minutes: minutes), minutes: minutes, usedPercent: used, resetsAt: resets)
        }
        guard !windows.isEmpty else { return nil }
        let ts = UsageWindow.date((object["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601) })
        return UsageSnapshot(provider: .codex, windows: windows.sorted { $0.minutes < $1.minutes },
                             plan: limits["plan_type"] as? String, fetchedAt: ts)
    }

    /// Newest rollout files (by modification time), walking `YYYY/MM/DD` folders newest first.
    private func newestRollouts(limit: Int) -> [(url: URL, modified: Date)] {
        let fm = FileManager.default
        func children(_ dir: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var found: [(url: URL, modified: Date)] = []
        var days = 0
        outer: for year in children(sessionsRoot) {
            for month in children(year) {
                for day in children(month) {
                    for file in children(day) where file.lastPathComponent.hasPrefix("rollout-") && file.pathExtension == "jsonl" {
                        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                        found.append((file, modified))
                    }
                    days += 1
                    if days >= 2 && found.count >= limit { break outer }
                    if days >= 31 { break outer }
                }
            }
        }
        return Array(found.sorted { $0.modified > $1.modified }.prefix(limit))
    }
}

/// Claude limits, passive only: Claude Code caches its usage answer in `~/.claude.json` → `cachedUsageUtilization`
/// (`fetchedAtMs`; `utilization.five_hour` / `seven_day` with `utilization` or `utilization_precise` and an ISO 8601
/// `resets_at`). AgentAwake only reads that one key; it never writes the file, never calls the network and never
/// touches the Keychain. Shown with its age; a window is dropped once its `resets_at` has passed.
@MainActor
final class ClaudeUsage: UsageProvider {
    let id = UsageProviderID.claude
    let configFile: URL
    private var cache: (modified: Date, snapshot: UsageSnapshot?)?

    init(configFile: URL) {
        self.configFile = configFile
    }

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeUsage {
        ClaudeUsage(configFile: home.appendingPathComponent(".claude.json"))
    }

    func snapshot(now: Date) -> UsageSnapshot? {
        guard let modified = (try? configFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return nil
        }
        if let cache, cache.modified == modified { return cache.snapshot }
        let snapshot = (try? Data(contentsOf: configFile)).flatMap(Self.parse)
        cache = (modified, snapshot)
        return snapshot
    }

    nonisolated static let windows: [(key: String, label: String, minutes: Int)] = [("five_hour", "5h", 300), ("seven_day", "7d", 10080)]

    /// Parses `~/.claude.json`, looking only at `cachedUsageUtilization`.
    nonisolated static func parse(_ data: Data) -> UsageSnapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cached = object["cachedUsageUtilization"] as? [String: Any],
              let utilization = cached["utilization"] as? [String: Any] else { return nil }
        let windows = Self.windows.compactMap { key, label, minutes -> UsageWindow? in
            guard let window = utilization[key] as? [String: Any],
                  let used = ((window["utilization_precise"] as? NSNumber ?? window["utilization"] as? NSNumber)?.doubleValue)
                      .flatMap(UsageWindow.percent)
            else { return nil }
            let resets = UsageWindow.date((window["resets_at"] as? String).flatMap { try? Date($0, strategy: .iso8601) })
            return UsageWindow(label: label, minutes: minutes, usedPercent: used, resetsAt: resets)
        }
        guard !windows.isEmpty else { return nil }
        let fetched = UsageWindow.date((cached["fetchedAtMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) })
        return UsageSnapshot(provider: .claude, windows: windows, plan: nil, fetchedAt: fetched)
    }
}

/// Cursor spend, passive only. A usage-based Cursor plan caches its spend in Cursor's own settings database
/// (`state.vscdb`, key `aiSettings.enterprisePlanUsageSnapshot`): `periodStartMs` and `periodEndMs` of the billing
/// month, `fetchedAt`, and per month a `charts[].response` JSON string with `dailySpend[].spendCents` and
/// `effectiveLimitCents`. AgentAwake opens the database read-only and reads that key and the plan name
/// (`cursorAuth/stripeMembershipType`); it never writes it, never reads the login tokens and never calls the network.
/// Request-based plans (`isRequestBasedPricing`) and plans without a spend limit return nil.
@MainActor
final class CursorUsage: UsageProvider {
    let id = UsageProviderID.cursor
    let database: URL
    nonisolated static let usageKey = "aiSettings.enterprisePlanUsageSnapshot", planKey = "cursorAuth/stripeMembershipType"
    /// Cursor writes this database all the time, so it is read at most once a minute.
    nonisolated static let minimumInterval: TimeInterval = 60
    private var cache: (at: Date, modified: Date, snapshot: UsageSnapshot?)?

    init(database: URL) {
        self.database = database
    }

    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CursorUsage {
        CursorUsage(database: home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb"))
    }

    func snapshot(now: Date) -> UsageSnapshot? {
        let wal = URL(fileURLWithPath: database.path + "-wal")
        let stamps = [database, wal].compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        guard let modified = stamps.max(), FileManager.default.fileExists(atPath: database.path) else { return nil }
        if let cache, cache.modified == modified || now.timeIntervalSince(cache.at) < Self.minimumInterval { return cache.snapshot }
        let values = Self.read(database, keys: [Self.usageKey, Self.planKey])
        let snapshot = values[Self.usageKey].flatMap { Self.parse($0, plan: values[Self.planKey]) }
        cache = (now, modified, snapshot)
        return snapshot
    }

    /// Reads a few `ItemTable` values from a VS Code-style state database, read-only. Missing keys are left out.
    nonisolated static func read(_ file: URL, keys: [String]) -> [String: Data] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ?1", -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var values: [String: Data] = [:]
        for key in keys {
            sqlite3_reset(statement)
            sqlite3_bind_text(statement, 1, key, -1, transient)
            guard sqlite3_step(statement) == SQLITE_ROW else { continue }
            let count = Int(sqlite3_column_bytes(statement, 0))
            if count > 0, count <= 1 << 20, let bytes = sqlite3_column_blob(statement, 0) {
                values[key] = Data(bytes: bytes, count: count)
            }
        }
        return values
    }

    /// Parses the cached snapshot; `plan` is the raw `stripeMembershipType` value (`"enterprise"`, quoted or not).
    nonisolated static func parse(_ data: Data, plan: Data?) -> UsageSnapshot? {
        func number(_ value: Any?) -> Double? {
            if let n = value as? NSNumber { return n.doubleValue }
            if let s = value as? String { return Double(s) }
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["isRequestBasedPricing"] as? Bool) != true,
              let start = number(object["periodStartMs"]), let end = number(object["periodEndMs"]), end > start,
              let chart = (object["charts"] as? [[String: Any]])?.first(where: { number($0["periodStartMs"]) == start }),
              let text = chart["response"] as? String,
              let response = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let limit = number(response["effectiveLimitCents"]), limit > 0, limit < 1e9
        else { return nil }
        let days = response["dailySpend"] as? [[String: Any]] ?? []
        let spent = days.reduce(0.0) { $0 + max(number($1["spendCents"]) ?? 0, 0) }
        guard spent.isFinite, spent < 1e9, let used = UsageWindow.percent(spent / limit * 100) else { return nil }
        let window = UsageWindow(label: "mo", minutes: Int((end - start) / 60_000), usedPercent: used,
                                 resetsAt: UsageWindow.date(Date(timeIntervalSince1970: end / 1000)),
                                 spend: UsageSpend(cents: Int(spent.rounded()), limitCents: Int(limit.rounded())))
        let fetched = UsageWindow.date(number(chart["fetchedAt"] ?? object["fetchedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) })
        let planName = plan.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")) }
            .flatMap { $0.isEmpty || $0.count > 24 ? nil : $0 }
        return UsageSnapshot(provider: .cursor, windows: [window], plan: planName, fetchedAt: fetched)
    }
}
