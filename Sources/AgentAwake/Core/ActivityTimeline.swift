import Foundation
import Observation

/// Owns the activity cells (design.md §6): per-session minute buckets for the 12-minute strips (memory only), and the
/// 7-day × 24-hour agent-minutes store persisted to `activity.json` (counts only: no names, folders, tools or paths).
///
/// Fed only by `AgentMonitor`: `record(_:)` for each `ActivityEvent`, `observe(_:now:)` on every refresh (marks the
/// current minute of each working / waiting session), and `recordAwake(at:holdingSleep:lidClosed:)` from `SleepGuard`.
@Observable
@MainActor
final class ActivityTimeline {
    static let stripMinutes = 12
    /// Events are counted at most once per slot, so a minute holds 0 to 30 ticks.
    static let slotSeconds = 2
    static let maxTicksPerMinute = 60 / slotSeconds
    static let days = 7
    /// `activity.json` is written at most this often (and on quit).
    static let saveInterval: TimeInterval = 60

    /// One wall-clock minute (aligned to :00) of one session.
    struct Bucket: Equatable, Sendable {
        /// One bit per 2-second slot that saw an event.
        var slots: UInt32 = 0
        /// The session was working at some point in this minute (a tick also counts).
        var working = false
        /// The session was waiting for the user at some point in this minute.
        var needsYou = false

        var ticks: Int { slots.nonzeroBitCount }
        /// Ink step 0–4 (design.md §3 cell ramp).
        var step: Int { ActivityTimeline.step(ticks: ticks, working: working) }
    }

    /// What one strip cell draws.
    enum Cell: Equatable, Sendable {
        /// `cell0`…`cell4`.
        case ink(Int)
        /// Amber: a minute the session has been waiting for you, while it still is.
        case needsYou
        /// Red: the newest cell of a failed or stuck session.
        case danger
    }

    /// One day of the week heatmap.
    struct Day: Codable, Equatable, Sendable {
        /// Agent-minutes per local hour (one working minute of one session = 1). Always 24 entries.
        var hours: [Int] = Array(repeating: 0, count: 24)
        /// Minutes AgentAwake held sleep off with the lid closed.
        var lidClosed = 0

        var total: Int { hours.reduce(0, +) }
    }

    /// One row of the week card, oldest first; the last one is today.
    struct WeekDay: Equatable, Sendable {
        var date: Date
        var day: Day
    }

    /// Session id → minute index (`epoch seconds / 60`) → bucket. Only the last `stripMinutes` minutes are kept.
    private(set) var strips: [String: [Int: Bucket]] = [:]
    /// `yyyy-MM-dd` (local) → day. Today and the 6 days before.
    private(set) var days: [String: Day] = [:]
    /// False until the clamshell state has been read once; the UI hides the lid-closed line while false.
    private(set) var lidClosedKnown = false

    @ObservationIgnored private let storeURL: URL?
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var lastSave: Date?
    /// Highest minute added to the week store, persisted so minutes re-read after a restart aren't counted twice.
    @ObservationIgnored private var countedThrough = 0
    @ObservationIgnored private var skipThrough = 0
    @ObservationIgnored private var lastLidMinute: Int?

    /// `storeURL` nil keeps everything in memory (previews). `now` is the clock used to drop events that are already
    /// outside the strip window.
    init(storeURL: URL?, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.storeURL = storeURL
        self.calendar = calendar
        self.now = now
        load()
    }

    static func liveStoreURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/AgentAwake/activity.json")
    }

    // MARK: Steps (design.md §3)

    /// Strip cell step: `cell0` not working, `cell1` working with no events, `cell2` 1–4, `cell3` 5–14, `cell4` 15+.
    nonisolated static func step(ticks: Int, working: Bool) -> Int {
        switch ticks {
        case 0: working ? 1 : 0
        case 1...4: 2
        case 5...14: 3
        default: 4
        }
    }

    /// Week heatmap step from agent-minutes in one hour: 0, 1–15, 16–45, 46–90, 91+.
    nonisolated static func weekStep(minutes: Int) -> Int {
        switch minutes {
        case ..<1: 0
        case 1...15: 1
        case 16...45: 2
        case 46...90: 3
        default: 4
        }
    }

    // MARK: Feeding

    func record(_ event: ActivityEvent) {
        let minute = Self.minute(event.at)
        let current = Self.minute(now())
        guard minute > current - Self.stripMinutes else { return }
        let m = min(minute, current) // a clock a little ahead lands in the current minute
        switch event.kind {
        case .tick:
            let slot = (Int(event.at.timeIntervalSince1970.rounded(.down)) % 60) / Self.slotSeconds
            strips[event.sessionID, default: [:]][m, default: Bucket()].slots |= 1 << UInt32(slot)
            markWorking(event.sessionID, minute: m)
        case .state(let state):
            apply(state, id: event.sessionID, minute: m)
        }
    }

    /// Marks the current minute of every session from its state, drops strips of sessions that left the list,
    /// prunes minutes outside the window and days outside the week. Call on every monitor refresh.
    func observe(_ sessions: [AgentSession], now: Date) {
        let minute = Self.minute(now)
        let ids = Set(sessions.map(\.id))
        for id in strips.keys where !ids.contains(id) { strips[id] = nil }
        for session in sessions { apply(session.state, id: session.id, minute: minute) }
        let oldest = minute - Self.stripMinutes + 1
        for (id, buckets) in strips where buckets.keys.contains(where: { $0 < oldest }) {
            strips[id] = buckets.filter { $0.key >= oldest }
        }
        pruneDays(now: now)
    }

    /// Called by `SleepGuard` on every tick. Counts one lid-closed minute per wall-clock minute while it holds sleep
    /// off and the clamshell is closed. `lidClosed` nil means the clamshell state can't be read (desktop Macs).
    func recordAwake(at now: Date, holdingSleep: Bool, lidClosed: Bool?) {
        lidClosedKnown = lidClosed != nil
        guard holdingSleep, lidClosed == true else { return }
        let minute = Self.minute(now)
        guard minute != lastLidMinute else { return }
        lastLidMinute = minute
        days[dayKey(now), default: Day()].lidClosed += 1
        dirty = true
    }

    private func apply(_ state: AgentState, id: String, minute: Int) {
        switch state {
        case .working:
            markWorking(id, minute: minute)
        case .needsYou:
            strips[id, default: [:]][minute, default: Bucket()].needsYou = true
        case .done, .idle, .failed, .stuck:
            if strips[id] == nil { strips[id] = [:] }
        }
    }

    private func markWorking(_ id: String, minute: Int) {
        guard strips[id]?[minute]?.working != true else { return }
        strips[id, default: [:]][minute, default: Bucket()].working = true
        guard minute > skipThrough else { return }
        let date = Date(timeIntervalSince1970: TimeInterval(minute * 60))
        days[dayKey(date), default: Day()].hours[calendar.component(.hour, from: date)] += 1
        countedThrough = max(countedThrough, minute)
        dirty = true
    }

    // MARK: Reading

    /// The session's last 12 minute buckets, oldest first; the last one is the current minute.
    func buckets(for sessionID: String, now: Date) -> [Bucket] {
        let current = Self.minute(now)
        let strip = strips[sessionID] ?? [:]
        return (current - Self.stripMinutes + 1 ... current).map { strip[$0] ?? Bucket() }
    }

    /// The session's 12 cells, oldest first, with the state rules of design.md §6: every minute of the current wait
    /// is amber while the session still needs you; the newest cell is red while it is failed or stuck.
    func cells(for session: AgentSession, now: Date) -> [Cell] {
        var cells = buckets(for: session.id, now: now).map { Cell.ink($0.step) }
        switch session.state {
        case .needsYou:
            let current = Self.minute(now)
            let since = Self.minute(session.stateSince ?? now)
            for i in cells.indices where current - (cells.count - 1 - i) >= since { cells[i] = .needsYou }
        case .failed, .stuck:
            cells[cells.count - 1] = .danger
        case .working, .done, .idle:
            break
        }
        return cells
    }

    /// The week card: 7 days, oldest first, today last.
    func week(now: Date) -> [WeekDay] {
        let today = calendar.startOfDay(for: now)
        return (0..<Self.days).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return WeekDay(date: date, day: days[dayKey(date)] ?? Day())
        }
    }

    /// Total agent-minutes over the week.
    func weekTotal(now: Date) -> Int { week(now: now).reduce(0) { $0 + $1.day.total } }

    /// Total lid-closed awake minutes over the week.
    func weekLidClosed(now: Date) -> Int { week(now: now).reduce(0) { $0 + $1.day.lidClosed } }

    // MARK: Persistence

    private struct Stored: Codable {
        var version = 1
        var countedThrough: Int
        var days: [String: Day]
    }

    /// Writes `activity.json` if something changed and the last write is at least a minute old.
    func saveIfDue(now: Date) {
        guard dirty, lastSave.map({ now.timeIntervalSince($0) >= Self.saveInterval }) ?? true else { return }
        save(now: now)
    }

    /// Writes `activity.json` now (on quit).
    func save(now: Date = Date()) {
        guard let storeURL else { return }
        pruneDays(now: now)
        let stored = Stored(countedThrough: countedThrough, days: days)
        do {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(stored).write(to: storeURL, options: .atomic)
            dirty = false
            lastSave = now
        } catch {
            // Best effort: the week card keeps working from memory.
        }
    }

    /// `Clear activity history`: empties the week store and deletes `activity.json`. Live strips are kept.
    func clear() {
        days = [:]
        dirty = false
        if let storeURL { try? FileManager.default.removeItem(at: storeURL) }
    }

    private func load() {
        guard let storeURL, let data = try? Data(contentsOf: storeURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        days = stored.days.filter { $0.value.hours.count == 24 }
        countedThrough = stored.countedThrough
        skipThrough = stored.countedThrough
    }

    private func pruneDays(now: Date) {
        let keep = Set(week(now: now).map { dayKey($0.date) })
        if days.keys.contains(where: { !keep.contains($0) }) {
            days = days.filter { keep.contains($0.key) }
            dirty = true
        }
    }

    // MARK: Previews

    /// Fills the week store from `minutes(dayOffset, hour)` (0 = today; hours after now stay empty) and a lid-closed
    /// figure, in memory only (`NotchPreview`).
    func showPreviewWeek(now: Date, minutes: (Int, Int) -> Int) {
        let currentHour = calendar.component(.hour, from: now)
        for (index, weekDay) in week(now: now).enumerated() {
            let offset = Self.days - 1 - index
            var day = Day()
            for hour in 0..<24 where offset > 0 || hour <= currentHour { day.hours[hour] = minutes(offset, hour) }
            day.lidClosed = offset == 1 ? 310 : 0
            days[dayKey(weekDay.date)] = day
        }
        lidClosedKnown = true
    }

    // MARK: Time

    nonisolated static func minute(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 / 60).rounded(.down))
    }

    private func dayKey(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
