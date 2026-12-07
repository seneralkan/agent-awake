import Foundation
import Testing
@testable import AgentAwake

/// Codex, Claude and Cursor usage parsing (fixtures only), expired windows, settings and threshold alerts.
@MainActor
@Suite struct UsageTests {
    let world = World()

    static let codexLine = #"{"timestamp":"2026-04-12T17:54:21.123Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":5}},"rate_limits":{"limit_id":"codex","limit_name":null,"primary":{"used_percent":12.0,"window_minutes":300,"resets_at":1776034477},"secondary":{"used_percent":2.5,"window_minutes":10080,"resets_at":1776621277},"credits":null,"plan_type":"plus"}}}"#

    static let claudeJSON = """
    {"numStartups": 3, "oauthAccount": {"emailAddress": "private@example.com"},
     "cachedUsageUtilization": {"fetchedAtMs": 1796410407687, "accountUuid": "x",
       "utilization": {
         "five_hour": {"utilization": 69, "utilization_precise": 68.5, "resets_at": "2026-12-04T21:49:59.727254+00:00", "limit_dollars": null},
         "seven_day": {"utilization": 53, "resets_at": "2026-12-06T06:59:59.727279+00:00"},
         "seven_day_opus": null, "extra_usage": {"is_enabled": false},
         "limits": [{"kind": "session", "percent": 69}]}}}
    """

    @Test func codexRateLimitsParse() throws {
        let snapshot = try #require(CodexUsage.parse(line: Substring(Self.codexLine)))
        #expect(snapshot.provider == .codex)
        #expect(snapshot.plan == "plus")
        let fetched = try Date("2026-04-12T17:54:21.123Z", strategy: .iso8601)
        #expect(snapshot.fetchedAt == fetched)
        #expect(snapshot.windows == [
            UsageWindow(label: "5h", minutes: 300, usedPercent: 12, resetsAt: Date(timeIntervalSince1970: 1776034477)),
            UsageWindow(label: "7d", minutes: 10080, usedPercent: 2.5, resetsAt: Date(timeIntervalSince1970: 1776621277)),
        ])
    }

    @Test func codexOlderShapesAndOtherLimits() {
        // CLI 0.48: no limit_id, 299-minute primary, no secondary.
        let old = #"{"timestamp":"2025-10-27T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":0.0,"window_minutes":299,"resets_at":1761586086}}}}"#
        #expect(CodexUsage.parse(line: Substring(old))?.windows.map(\.label) == ["5h"])
        let other = Self.codexLine.replacingOccurrences(of: #""limit_id":"codex""#, with: #""limit_id":"gpt-5-pro""#)
        #expect(CodexUsage.parse(line: Substring(other)) == nil)
        #expect(CodexUsage.parse(line: #"{"payload":{"type":"token_count","rate_limits":null}}"#) == nil)
        #expect(CodexUsage.parse(line: "not json") == nil)
        #expect(UsageWindow.label(minutes: 10080) == "7d")
        #expect(UsageWindow.label(minutes: 60) == "1h")
    }

    @Test func codexReadsTheNewestRolloutsLatestLimits() {
        let usage = CodexUsage(sessionsRoot: world.codexSessions)
        #expect(usage.snapshot(now: world.clock) == nil)
        let newer = Self.codexLine.replacingOccurrences(of: #""used_percent":12.0"#, with: #""used_percent":40.0"#)
        world.codexRollout("11111111-2222-3333-4444-555555555555",
                           lines: [Self.codexLine, newer, #"{"type":"response_item","payload":{"type":"message"}}"#])
        #expect(usage.snapshot(now: world.clock)?.windows.first?.usedPercent == 40)
    }

    @Test func claudeCachedUtilizationParses() throws {
        let snapshot = try #require(ClaudeUsage.parse(Data(Self.claudeJSON.utf8)))
        #expect(snapshot.provider == .claude)
        #expect(snapshot.fetchedAt == Date(timeIntervalSince1970: 1796410407.687))
        #expect(snapshot.windows.map(\.label) == ["5h", "7d"])
        #expect(snapshot.windows.map(\.usedPercent) == [68.5, 53]) // precise when present
        #expect(abs((snapshot.windows[0].resetsAt?.timeIntervalSince1970 ?? 0) - 1796420999.727254) < 0.001)
        #expect(snapshot.plan == nil)
        #expect(ClaudeUsage.parse(Data(#"{"numStartups":1}"#.utf8)) == nil)
        #expect(ClaudeUsage.parse(Data("[]".utf8)) == nil)
    }

    @Test func claudeReadsTheFileOnlyWhenItChanges() throws {
        let file = world.home.appendingPathComponent(".claude.json")
        let usage = ClaudeUsage(configFile: file)
        #expect(usage.snapshot(now: world.clock) == nil)
        try Data(Self.claudeJSON.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: world.clock], ofItemAtPath: file.path)
        #expect(usage.snapshot(now: world.clock)?.windows.count == 2)
    }

    @Test func absurdPercentagesAndTimesAreClampedAtParseTime() throws {
        let codex = #"{"timestamp":"2026-04-12T17:54:21.123Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":1e300,"window_minutes":300,"resets_at":1e300},"secondary":{"used_percent":-5,"window_minutes":10080,"resets_at":-1e300}}}}"#
        let parsed = try #require(CodexUsage.parse(line: Substring(codex)))
        #expect(parsed.windows.map(\.usedPercent) == [100, 0])
        #expect(parsed.windows.map(\.resetsAt) == [nil, nil])

        let claude = """
        {"cachedUsageUtilization": {"fetchedAtMs": 1e300, "utilization": {
          "five_hour": {"utilization_precise": 1e300, "resets_at": "9999-12-31T23:59:59Z"},
          "seven_day": {"utilization": -1, "resets_at": "2026-12-06T06:59:59.727279+00:00"}}}}
        """
        let snapshot = try #require(ClaudeUsage.parse(Data(claude.utf8)))
        #expect(snapshot.windows.map(\.usedPercent) == [100, 0])
        #expect(snapshot.windows[0].resetsAt == nil)
        #expect(snapshot.windows[1].resetsAt != nil)
        #expect(snapshot.fetchedAt == nil)
    }

    @Test func expiredWindowsAreDropped() throws {
        let snapshot = try #require(ClaudeUsage.parse(Data(Self.claudeJSON.utf8)))
        let afterFiveHourReset = Date(timeIntervalSince1970: 1796421000)
        #expect(snapshot.current(at: afterFiveHourReset).windows.map(\.label) == ["7d"])
    }

    // MARK: Service

    final class FakeProvider: UsageProvider {
        let id: UsageProviderID
        var value: UsageSnapshot?
        init(_ id: UsageProviderID) { self.id = id }
        func snapshot(now: Date) -> UsageSnapshot? { value }
    }

    private func snapshot(_ id: UsageProviderID, _ percents: [Double], resets: Date) -> UsageSnapshot {
        UsageSnapshot(provider: id, windows: percents.enumerated().map { i, p in
            UsageWindow(label: i == 0 ? "5h" : "7d", minutes: i == 0 ? 300 : 10080, usedPercent: p, resetsAt: resets)
        }, fetchedAt: world.clock)
    }

    @Test func providersAreOnByDefaultAndCanBeTurnedOff() {
        let claude = FakeProvider(.claude)
        claude.value = snapshot(.claude, [10], resets: world.clock + 3600)
        let service = UsageService(providers: [claude], defaults: world.defaults, now: { [unowned world] in world.clock })
        #expect(service.isEnabled(.claude) && service.isEnabled(.codex))
        service.refresh(now: world.clock)
        #expect(service.snapshots[.claude]?.windows.count == 1)
        service.setEnabled(.claude, false)
        #expect(!service.isEnabled(.claude))
        #expect(service.snapshots.isEmpty)
        #expect(world.defaults.bool(forKey: "usage.claude") == false)
    }

    @Test func unknownWhenTheProviderHasNothingOrEveryWindowExpired() {
        let codex = FakeProvider(.codex)
        let service = UsageService(providers: [codex], defaults: world.defaults)
        service.refresh(now: world.clock)
        #expect(service.snapshots[.codex] == nil)
        // Every window reset since: kept without windows, so the card can say `no data since <fetchedAt>`.
        codex.value = snapshot(.codex, [50], resets: world.clock - 1)
        service.refresh(now: world.clock)
        #expect(service.snapshots[.codex]?.windows == [])
        #expect(service.snapshots[.codex]?.fetchedAt == world.clock)
        #expect(service.mostCritical == nil)
        // Without a time it can't say since when: unknown.
        codex.value?.fetchedAt = nil
        service.refresh(now: world.clock)
        #expect(service.snapshots[.codex] == nil)
    }

    @Test func theCardListsOnlyProvidersWithData() {
        let claude = FakeProvider(.claude), codex = FakeProvider(.codex), cursor = FakeProvider(.cursor)
        let service = UsageService(providers: [claude, codex, cursor], defaults: world.defaults)
        service.refresh(now: world.clock)
        #expect(service.shownProviders == [.claude, .codex, .cursor])
        cursor.value = snapshot(.cursor, [15], resets: world.clock + 3600)
        service.refresh(now: world.clock)
        #expect(service.shownProviders == [.cursor])
        service.setEnabled(.cursor, false)
        #expect(service.shownProviders == [.claude, .codex])
    }

    // MARK: Cursor

    /// Cursor's cached snapshot as it stores it: the month's chart response is a JSON string inside the JSON.
    static func cursorSnapshot(limit: Int = 8000, requestBased: Bool = false) -> String {
        let current = #"{"dailySpend":[{"day":"1796169600000","category":"default","spendCents":39,"totalTokens":"355737"},{"day":"1796256000000","category":"default","spendCents":1175,"totalTokens":"21047556"}],"categories":["default"],"effectiveLimitCents":"# + "\(limit)}"
        let previous = #"{"dailySpend":[{"spendCents":7000}],"effectiveLimitCents":8000}"#
        let object: [String: Any] = [
            "version": 2, "authId": "auth0|x", "teamId": 1, "userId": 2,
            "periodStartMs": 1796083200000, "periodEndMs": 1798761600000,
            "isRequestBasedPricing": requestBased, "fetchedAt": 1796308393034,
            "charts": [
                ["periodStartMs": 1796083200000, "periodEndMs": 1798761600000, "spendType": "all", "fetchedAt": 1796308393117, "response": current],
                ["periodStartMs": 1793491200000, "periodEndMs": 1796083200000, "spendType": "all", "fetchedAt": 1796308393849, "response": previous],
            ],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    @Test func cursorSpendParsesForTheCurrentMonthOnly() throws {
        let snapshot = try #require(CursorUsage.parse(Data(Self.cursorSnapshot().utf8), plan: Data(#""enterprise""#.utf8)))
        #expect(snapshot.provider == .cursor)
        #expect(snapshot.plan == "enterprise")
        #expect(snapshot.fetchedAt == Date(timeIntervalSince1970: 1796308393.117))
        let window = try #require(snapshot.windows.first)
        #expect(snapshot.windows.count == 1)
        #expect(window.label == "mo")
        #expect(window.spend == UsageSpend(cents: 1214, limitCents: 8000))
        #expect(abs(window.usedPercent - 15.175) < 0.0001)
        #expect(window.resetsAt == Date(timeIntervalSince1970: 1798761600))
    }

    @Test func cursorWithoutASpendLimitOrRequestBasedIsNotShown() {
        #expect(CursorUsage.parse(Data(Self.cursorSnapshot(limit: 0).utf8), plan: nil) == nil)
        #expect(CursorUsage.parse(Data(Self.cursorSnapshot(requestBased: true).utf8), plan: nil) == nil)
        #expect(CursorUsage.parse(Data("not json".utf8), plan: nil) == nil)
    }

    @Test func spendText() {
        #expect(UsageSpend(cents: 1214, limitCents: 8000).text == "$12.14 / $80")
        #expect(UsageSpend(cents: 5, limitCents: 2050).text == "$0.05 / $20.50")
    }

    @Test func cursorReadsItsStateDatabaseReadOnly() throws {
        let file = world.home.appendingPathComponent("state.vscdb")
        let sqlite = Process()
        sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        let quoted = Self.cursorSnapshot().replacingOccurrences(of: "'", with: "''")
        sqlite.arguments = [file.path, """
            CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);
            INSERT INTO ItemTable VALUES ('aiSettings.enterprisePlanUsageSnapshot', '\(quoted)');
            INSERT INTO ItemTable VALUES ('cursorAuth/stripeMembershipType', 'enterprise');
            INSERT INTO ItemTable VALUES ('cursorAuth/accessToken', 'secret');
            """]
        try sqlite.run()
        sqlite.waitUntilExit()
        let before = try Data(contentsOf: file)
        let provider = CursorUsage(database: file)
        let snapshot = try #require(provider.snapshot(now: world.clock))
        #expect(snapshot.plan == "enterprise")
        #expect(snapshot.windows.first?.spend?.cents == 1214)
        #expect(try Data(contentsOf: file) == before)
        #expect(CursorUsage(database: world.home.appendingPathComponent("missing.vscdb")).snapshot(now: world.clock) == nil)
    }

    @Test func thresholdsFireOncePerWindowCrossing() {
        let claude = FakeProvider(.claude)
        let service = UsageService(providers: [claude], defaults: world.defaults)
        var fired: [UsageAlert] = []
        service.onAlert = { fired.append($0) }
        let resets = world.clock + 3600

        claude.value = snapshot(.claude, [79.9, 10], resets: resets)
        service.refresh(now: world.clock)
        #expect(fired.isEmpty)
        claude.value = snapshot(.claude, [80, 10], resets: resets)
        service.refresh(now: world.clock)
        claude.value = snapshot(.claude, [88, 10], resets: resets)
        service.refresh(now: world.clock)
        #expect(fired.map(\.threshold) == [80])
        claude.value = snapshot(.claude, [96, 10], resets: resets)
        service.refresh(now: world.clock)
        service.refresh(now: world.clock)
        #expect(fired.map(\.threshold) == [80, 95])
        #expect(fired.last?.window.label == "5h")

        // A new window (after reset) can fire again; a jump straight to 95 fires only 95.
        claude.value = snapshot(.claude, [97, 10], resets: resets + 5 * 3600)
        service.refresh(now: world.clock)
        #expect(fired.map(\.threshold) == [80, 95, 95])
        #expect(service.alerts == fired)
        #expect(service.mostCritical?.provider == .claude)
        #expect(service.mostCritical?.window.usedPercent == 97)
    }
}
