import Foundation

// Non-visual rules of the notch: which rows show, durations, countdowns, the awake line, live activities and the
// VoiceOver summary. Pure functions of their inputs, so they are unit-tested without a window.

// MARK: - Rows

enum NotchRows {
    /// A done row stays in the collapsed grid this long (dimmed), then fades out (design.md §6).
    static let doneHold: TimeInterval = 3

    /// The collapsed grid's layout: the top three rows, the overflow count and the column count.
    struct Collapsed: Equatable {
        var rows: [AgentSession]
        /// Sessions not drawn (4+ sessions).
        var hidden: Int
        /// A hidden session needs you: `+N` turns amber.
        var hiddenNeedsYou: Bool
        /// 6, or 4 with overflow.
        var columns: Int
    }

    /// Sessions the collapsed shape draws, in row order: everything but idle, and done sessions only during the
    /// 3 s after they finished. Empty means nothing is drawn and no window is on screen.
    static func visible(_ notchSessions: [AgentSession], now: Date) -> [AgentSession] {
        notchSessions.filter { session in
            switch session.state {
            case .idle: false
            case .done: now.timeIntervalSince(session.stateSince ?? .distantPast) < doneHold
            default: true
            }
        }
    }

    static func collapsed(_ notchSessions: [AgentSession], now: Date) -> Collapsed {
        let visible = visible(notchSessions, now: now)
        let rows = Array(visible.prefix(NotchLayout.collapsedRowCap))
        let hidden = visible.dropFirst(NotchLayout.collapsedRowCap)
        return Collapsed(rows: rows, hidden: hidden.count, hiddenNeedsYou: hidden.contains { $0.rank == 0 },
                         columns: hidden.isEmpty ? 6 : 4)
    }

    /// When the next done row leaves the collapsed grid, so the controller can re-evaluate then.
    static func nextDoneExpiry(_ notchSessions: [AgentSession], now: Date) -> Date? {
        notchSessions.compactMap { session -> Date? in
            guard session.state == .done, let since = session.stateSince else { return nil }
            let end = since.addingTimeInterval(doneHold)
            return end > now ? end : nil
        }.min()
    }

    /// Rows for lists (expanded, menu bar panel): the notch rows, then idle sessions. `cursor-agent` processes are
    /// liveness only and never listed.
    static func list(notchSessions: [AgentSession], all: [AgentSession]) -> [AgentSession] {
        notchSessions + all.filter { $0.state == .idle && !ProcessSource.livenessOnly.contains($0.tool) }
    }
}

// MARK: - Durations (design.md §8)

enum DurationFormat {
    /// `<1m`, `14m`, `1h 05m`, `2d 3h` (Arabic: `14 د`, `1 س 05 د`).
    static func short(_ seconds: TimeInterval, lang: Language) -> String {
        let minutes = Int(max(seconds, 0) / 60)
        let (m, h, d) = units(lang)
        if minutes < 1 { return lang == .ar ? "<1 \(m)" : "<1\(m)" }
        if minutes < 60 { return join([(minutes, m)], lang: lang, pad: false) }
        if minutes < 24 * 60 { return join([(minutes / 60, h), (minutes % 60, m)], lang: lang, pad: true) }
        let hours = minutes / 60
        return join([(hours / 24, d), (hours % 24, h)], lang: lang, pad: false)
    }

    /// Totals in hours and minutes, no days: `38h 20m`, `5h 10m`, `20m`, `0m`.
    static func hours(minutes total: Int, lang: Language) -> String {
        let (m, h, _) = units(lang)
        if total < 60 { return join([(max(total, 0), m)], lang: lang, pad: false) }
        return join([(total / 60, h), (total % 60, m)], lang: lang, pad: true)
    }

    private static func units(_ lang: Language) -> (String, String, String) {
        lang == .ar ? ("د", "س", "ي") : ("m", "h", "d")
    }

    private static func join(_ parts: [(Int, String)], lang: Language, pad: Bool) -> String {
        parts.enumerated().map { index, part in
            let value = index > 0 && pad ? String(format: "%02d", part.0) : "\(part.0)"
            return lang == .ar ? "\(value) \(part.1)" : "\(value)\(part.1)"
        }.joined(separator: " ")
    }

    /// The row's duration column (design.md §8): working → since the turn started; needs you → how long it has
    /// waited; done → the turn's length; failed → since it stopped; stuck and idle → since the last activity.
    static func rowSeconds(_ session: AgentSession, now: Date) -> TimeInterval? {
        switch session.state {
        case .working:
            (session.turnStartedAt ?? session.stateSince).map { now.timeIntervalSince($0) }
        case .needsYou, .failed:
            session.stateSince.map { now.timeIntervalSince($0) }
        case .done:
            session.stateSince.flatMap { end in session.turnStartedAt.map { end.timeIntervalSince($0) } }
        case .stuck, .idle:
            (session.lastEvent ?? session.stateSince).map { now.timeIntervalSince($0) }
        }
    }

    static func row(_ session: AgentSession, now: Date, lang: Language) -> String {
        rowSeconds(session, now: now).map { short($0, lang: lang) } ?? ""
    }
}

// MARK: - Words

extension AgentState {
    /// The row's state word (design.md §8).
    var wordKey: L10nKey {
        switch self {
        case .working: .stateWorking
        case .needsYou(.permission): .stateNeedsApproval
        case .needsYou(.input): .stateWaitingInput
        case .done: .stateDone
        case .failed: .stateFailed
        case .stuck: .stateStuck
        case .idle: .stateIdle
        }
    }
}

enum UsageText {
    /// `resets in 1h 48m` under 24 h, else `resets Mon 09:00` (system 24h/12h setting).
    static func countdown(_ resetsAt: Date?, now: Date, lang: Language, capitalized: Bool = false) -> String {
        guard let resetsAt else { return lang.t(.usageNotAvailable) }
        let left = resetsAt.timeIntervalSince(now)
        if left < 24 * 3600 {
            return lang.f(capitalized ? .liveResetsIn : .usageResetsIn, DurationFormat.short(left, lang: lang))
        }
        return lang.f(.usageResetsAt, dayTime(resetsAt, lang: lang))
    }

    /// `Mon 09:00` in the UI language, with Western digits.
    static func dayTime(_ date: Date, lang: Language) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate(uses24h ? "EEEHHmm" : "EEEhmm")
        return formatter.string(from: date)
    }

    /// `12 Apr` in the UI language.
    static func day(_ date: Date, lang: Language) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter.string(from: date)
    }

    static func time(_ date: Date, lang: Language) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate(uses24h ? "HHmm" : "hmm")
        return formatter.string(from: date)
    }

    /// The system's clock setting (not the UI language's).
    static var uses24h: Bool {
        (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "H").contains("H")
    }

    /// `62%`, or `—` when unknown.
    static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
    }
}

// MARK: - Awake line (design.md §8)

/// Inputs of the awake line and the awake/hero cell.
struct AwakeStatus: Equatable {
    var enabled = true
    var sleepDisabled = false
    var batteryBlocked = false
    var onBattery = false
    var batteryPercent = 100
    var batteryFloor = 20
    /// Sessions working or stuck.
    var working = 0
    var needsYou = 0

    enum Cell: Equatable { case awake, needsYou, battery, idle }

    /// The hero and awake cell: amber while anything needs you, red at the battery floor, ink white while blocking
    /// sleep, an outline when idle or paused.
    var cell: Cell {
        if !enabled { return .idle }
        if needsYou > 0 { return .needsYou }
        if batteryBlocked { return .battery }
        return sleepDisabled ? .awake : .idle
    }

    func line(_ lang: Language) -> String {
        if !enabled { return lang.t(.pausedLine) }
        let agents: String = if working > 0 {
            working == 1 ? lang.t(.oneAgentWorking) : lang.f(.agentsWorking, working)
        } else if needsYou > 0 {
            needsYou == 1 ? lang.t(.oneAgentNeedsYou) : lang.f(.agentsNeedYou, needsYou)
        } else {
            lang.t(.noAgentsWorking)
        }
        if sleepDisabled {
            let power = onBattery ? lang.f(.batteryFloorLine, batteryFloor) : lang.t(.onPower)
            return [lang.t(.awake), agents, power].joined(separator: " · ")
        }
        if batteryBlocked {
            return [lang.t(.sleepAllowed), lang.f(.batteryBelowFloor, batteryPercent, batteryFloor)].joined(separator: " · ")
        }
        return [lang.t(.sleepAllowed), agents].joined(separator: " · ")
    }

    static func counts(_ sessions: [AgentSession]) -> (working: Int, needsYou: Int) {
        (sessions.filter { $0.state == .working || $0.state == .stuck }.count, sessions.filter { $0.rank == 0 }.count)
    }
}

// MARK: - Live activities (design.md §7)

/// One event moment: the notch grows for 3 s to show it.
struct LiveActivity: Equatable {
    /// In priority order: needs you, usage ≥ 95%, failed, finished, usage ≥ 80%.
    enum Kind: Int, Comparable {
        case needsYou, usageCritical, failed, done, usageWarning

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }

        /// Shown in a full-screen Space too.
        var showsInFullScreen: Bool { self == .needsYou || self == .usageCritical }
        /// Announced to VoiceOver.
        var announces: Bool { showsInFullScreen }
    }

    var kind: Kind
    /// Session events: the sessions (more than one when merged).
    var sessions: [AgentSession] = []
    var usage: UsageAlert?
    var at: Date

    static func session(_ session: AgentSession, at: Date) -> LiveActivity? {
        let kind: Kind
        switch session.state {
        case .needsYou: kind = .needsYou
        case .failed: kind = .failed
        case .done: kind = .done
        case .working, .idle, .stuck: return nil
        }
        return LiveActivity(kind: kind, sessions: [session], at: at)
    }

    static func usage(_ alert: UsageAlert) -> LiveActivity {
        LiveActivity(kind: alert.threshold >= 95 ? .usageCritical : .usageWarning, usage: alert, at: alert.at)
    }

    /// Line 1 and line 2 (design.md §8 live activities).
    func lines(_ lang: Language, now: Date) -> (title: String, detail: String) {
        if let usage {
            let title = lang.f(.liveUsageAt, usage.provider.displayName, usage.window.label, usage.threshold)
            return (title, UsageText.countdown(usage.window.resetsAt, now: now, lang: lang, capitalized: true))
        }
        if sessions.count > 1 {
            let key: L10nKey = switch kind {
            case .needsYou: .liveSessionsNeedYou
            case .failed: .liveSessionsFailed
            default: .liveSessionsFinished
            }
            return (lang.f(key, sessions.count), sessions.map(\.displayTitle).joined(separator: lang == .ar ? "، " : ", "))
        }
        guard let session = sessions.first else { return ("", "") }
        switch session.state {
        case .needsYou(.permission):
            let word = lang.t(.stateNeedsApproval)
            return (session.displayTitle, session.lastTool.map { "\(word) · \($0)" } ?? word)
        case .needsYou(.input):
            return (session.displayTitle, lang.t(.liveWaitingInput))
        case .failed:
            return (session.displayTitle, lang.t(.liveFailed))
        default:
            let length = DurationFormat.rowSeconds(session, now: now).map { " · " + DurationFormat.short($0, lang: lang) } ?? ""
            return (session.displayTitle, lang.t(.liveFinished) + length)
        }
    }
}

/// One live activity at a time, 3 s each, in priority order; same-kind session events within 3 s merge.
struct LiveActivityQueue: Equatable {
    static let hold = Motion.liveHold
    static let mergeWindow: TimeInterval = 3

    private(set) var current: LiveActivity?
    private(set) var currentUntil: Date?
    private(set) var pending: [LiveActivity] = []

    /// Adds an event. Dropped while peek or expanded is open (the rows update in place), and in a full-screen Space
    /// unless it is needs you or usage ≥ 95%. Returns true when `current` changed.
    @discardableResult
    mutating func push(_ activity: LiveActivity, now: Date, open: Bool, fullScreen: Bool) -> Bool {
        if open { return false }
        if fullScreen && !activity.kind.showsInFullScreen { return false }
        if activity.usage == nil {
            if var shown = current, shown.kind == activity.kind, shown.usage == nil,
               activity.at.timeIntervalSince(shown.at) < Self.mergeWindow {
                shown.sessions = merged(shown.sessions, activity.sessions)
                current = shown
                return true
            }
            if let i = pending.firstIndex(where: { $0.kind == activity.kind && $0.usage == nil
                                                  && activity.at.timeIntervalSince($0.at) < Self.mergeWindow }) {
                pending[i].sessions = merged(pending[i].sessions, activity.sessions)
                return false
            }
        }
        pending.append(activity)
        pending.sort { $0.kind != $1.kind ? $0.kind < $1.kind : $0.at < $1.at }
        if current == nil { return advance(now: now) }
        return false
    }

    /// Ends the current activity once its 3 s are up and shows the next one. Returns true when `current` changed.
    @discardableResult
    mutating func advance(now: Date) -> Bool {
        if let until = currentUntil, now < until { return false }
        let before = current
        current = pending.isEmpty ? nil : pending.removeFirst()
        currentUntil = current.map { _ in now.addingTimeInterval(Self.hold) }
        return before != current
    }

    /// Drops everything (peek or expanded opened, or nothing left to show).
    mutating func clear() {
        current = nil
        currentUntil = nil
        pending = []
    }

    private func merged(_ a: [AgentSession], _ b: [AgentSession]) -> [AgentSession] {
        a + b.filter { s in !a.contains { $0.id == s.id } }
    }
}

/// Turns changes of the session list into live activities: a session newly needing you, failed or done.
struct SessionTransitions {
    private var last: [String: AgentState]?

    /// The first call only remembers the states (no events for what was already there at launch).
    mutating func diff(_ sessions: [AgentSession], now: Date) -> [LiveActivity] {
        defer { last = Dictionary(sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a }) }
        guard let last else { return [] }
        return sessions.compactMap { session in
            guard last[session.id] != session.state else { return nil }
            if case .needsYou = last[session.id], case .needsYou = session.state { return nil }
            return LiveActivity.session(session, at: now)
        }
    }
}

// MARK: - Accessibility (design.md §12)

enum NotchAccessibility {
    /// `busy` (mostly cell3 and up), `active` (cell2), `quiet` (cell1), from the last 3 minutes.
    static func activityWord(_ cells: [ActivityTimeline.Cell], lang: Language) -> String {
        let steps = cells.suffix(3).map { cell -> Int in
            if case .ink(let step) = cell { return step }
            return 0
        }
        let average = steps.isEmpty ? 0 : Double(steps.reduce(0, +)) / Double(steps.count)
        return lang.t(average >= 2.5 ? .a11yBusy : average >= 1.5 ? .a11yActive : .a11yQuiet)
    }

    /// `3 agents. billing-migration, codex, needs approval, waiting 2 minutes. … Claude 5 hour usage 62 percent`
    static func summary(sessions: [AgentSession], cells: (AgentSession) -> [ActivityTimeline.Cell], now: Date,
                        usage: (provider: UsageProviderID, window: UsageWindow)?, lang: Language) -> String {
        var parts = [sessions.count == 1 ? lang.t(.a11yOneAgent) : lang.f(.a11yAgents, sessions.count)]
        for session in sessions {
            var words = [session.displayTitle, session.tool, lang.t(session.state.wordKey).lowercased(with: lang.locale)]
            switch session.state {
            case .needsYou:
                let waited = session.stateSince.map { now.timeIntervalSince($0) } ?? 0
                words.append(lang.f(.a11yWaiting, spoken(waited, lang: lang)))
            case .working:
                words.append(activityWord(cells(session), lang: lang))
            default:
                break
            }
            parts.append(words.joined(separator: lang == .ar ? "، " : ", "))
        }
        if let usage {
            parts.append(lang.f(.a11yUsage, usage.provider.displayName, spokenWindow(usage.window, lang: lang),
                                Int(usage.window.usedPercent.rounded())))
        }
        return parts.joined(separator: ". ")
    }

    /// `2 minutes`, `1 hour, 5 minutes` in the UI language.
    static func spoken(_ seconds: TimeInterval, lang: Language) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        var calendar = Calendar.current
        calendar.locale = lang.locale
        formatter.calendar = calendar
        return formatter.string(from: max(seconds, 60)) ?? ""
    }

    static func spokenWindow(_ window: UsageWindow, lang: Language) -> String {
        window.minutes >= 1440 ? lang.f(.a11yDays, window.minutes / 1440) : lang.f(.a11yHours, max(1, window.minutes / 60))
    }
}

// MARK: - Click to focus (Phase 4)

/// Finds the terminal or IDE that owns a session: walks the parent process chain from the session's pid to the
/// first process that is a regular app.
struct HostAppResolver {
    /// Parent pid, or nil when the process is gone.
    var parent: (pid_t) -> pid_t?
    /// Whether the pid is a regular (Dock) app that can be brought forward.
    var isApp: (pid_t) -> Bool
    var maxDepth = 32

    func hostApp(for pid: pid_t) -> pid_t? {
        var current = pid
        var seen: Set<pid_t> = []
        for _ in 0..<maxDepth {
            guard current > 1, seen.insert(current).inserted else { return nil }
            if isApp(current) { return current }
            guard let next = parent(current) else { return nil }
            current = next
        }
        return nil
    }
}
