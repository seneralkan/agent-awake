import Foundation

/// A usage provider. All of them read what the tool itself cached on this Mac; none calls the network.
enum UsageProviderID: String, CaseIterable, Sendable {
    case claude, codex, cursor

    /// `Claude`, `Codex`, `Cursor` (design.md §8).
    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }
}

/// Money spent against a limit in a usage-based plan (Cursor), in cents.
struct UsageSpend: Equatable, Sendable {
    var cents: Int
    var limitCents: Int

    /// `$12.14 / $80`: cents shown only when the amount has them.
    var text: String { "\(Self.dollars(cents)) / \(Self.dollars(limitCents))" }

    static func dollars(_ cents: Int) -> String {
        cents % 100 == 0 ? "$\(cents / 100)" : String(format: "$%d.%02d", cents / 100, cents % 100)
    }
}

/// One limit window: `5h` or `7d`.
struct UsageWindow: Equatable, Sendable {
    /// `5h`, `7d` (Codex's weekly window is `7d` too).
    var label: String
    var minutes: Int
    /// 0–100.
    var usedPercent: Double
    var resetsAt: Date?
    /// Spend and limit, for plans billed by money rather than a rate limit. Shown instead of the countdown.
    var spend: UsageSpend? = nil

    /// A percentage read from a file: clamped to 0–100; nil when not finite. Keeps every `Int(…)` downstream safe.
    static func percent(_ value: Double) -> Double? {
        value.isFinite ? min(max(value, 0), 100) : nil
    }

    /// Times read from a file (resets, fetched) outside 2000–2100 are dropped as nonsense.
    static let saneDates = Date(timeIntervalSince1970: 946_684_800)...Date(timeIntervalSince1970: 4_102_444_800)

    static func date(_ date: Date?) -> Date? {
        date.flatMap { saneDates.contains($0) ? $0 : nil }
    }

    /// Label for a window length: under a day in hours (`5h`), else days (`7d`).
    static func label(minutes: Int) -> String {
        minutes >= 1440 ? "\(Int((Double(minutes) / 1440).rounded()))d" : "\(max(1, Int((Double(minutes) / 60).rounded())))h"
    }
}

/// What one provider reports: its windows, plan and when the numbers were taken.
struct UsageSnapshot: Equatable, Sendable {
    var provider: UsageProviderID
    var windows: [UsageWindow]
    /// `plus`, `pro`, `max`, … when known.
    var plan: String?
    /// When the source took these numbers (Claude: `fetchedAtMs`; Codex: the rollout line's time). The UI shows
    /// the age when it matters.
    var fetchedAt: Date?

    /// Without the windows whose `resetsAt` has passed (their numbers no longer mean anything). A snapshot left with
    /// no windows is still shown, as `no data since <fetchedAt>`.
    func current(at now: Date) -> UsageSnapshot {
        var copy = self
        copy.windows = windows.filter { ($0.resetsAt ?? .distantFuture) > now }
        return copy
    }

    /// The fullest window.
    var fullest: UsageWindow? { windows.max { $0.usedPercent < $1.usedPercent } }
}

/// A usage window crossing 80% or 95%, fired once per window per reset.
struct UsageAlert: Equatable, Sendable {
    var provider: UsageProviderID
    var window: UsageWindow
    /// 80 or 95.
    var threshold: Int
    var at: Date
}
