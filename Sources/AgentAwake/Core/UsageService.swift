import Foundation
import Observation

/// Schedules and caches the usage providers, and fires threshold alerts.
///
/// Local files only (Codex rollouts, Claude Code's cached usage in `~/.claude.json`): no network in v2.0. Each
/// provider has a switch (`usage.<provider>` in defaults, on by default because nothing leaves the Mac). Disabled
/// providers are not read and have no snapshot.
@Observable
@MainActor
final class UsageService {
    static let thresholds = [80, 95]
    /// Local files are re-checked this often (a cheap mtime check; parsing happens only on change).
    static let pollInterval: TimeInterval = 15

    /// Latest snapshot per enabled provider, with expired windows dropped. Missing = unknown ("—").
    private(set) var snapshots: [UsageProviderID: UsageSnapshot] = [:]
    /// Alerts fired so far this run, oldest first (at most the last 20).
    private(set) var alerts: [UsageAlert] = []

    /// Called once per window crossing of 80% or 95% (the UI shows the live activity).
    @ObservationIgnored var onAlert: ((UsageAlert) -> Void)?

    @ObservationIgnored private let providers: [any UsageProvider]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// Window key (provider, label, reset) → highest threshold already fired.
    @ObservationIgnored private var fired: [String: Int] = [:]
    @ObservationIgnored private var timer: Timer?
    /// Bumped by `setEnabled` so views re-read `isEnabled`.
    private var settingsVersion = 0

    init(providers: [any UsageProvider], defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.providers = providers
        self.defaults = defaults
        self.now = now
    }

    static func live() -> UsageService {
        UsageService(providers: [ClaudeUsage.live(), CodexUsage.live(), CursorUsage.live()], defaults: .standard)
    }

    // MARK: Settings

    func isEnabled(_ provider: UsageProviderID) -> Bool {
        _ = settingsVersion
        return defaults.object(forKey: Self.key(provider)) as? Bool ?? true
    }

    func setEnabled(_ provider: UsageProviderID, _ on: Bool) {
        defaults.set(on, forKey: Self.key(provider))
        settingsVersion += 1
        refresh(now: now())
    }

    static func key(_ provider: UsageProviderID) -> String { "usage.\(provider.rawValue)" }

    // MARK: Refresh

    func start() {
        refresh(now: now())
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refresh(now: self.now())
            }
        }
        timer?.tolerance = 5
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh(now: Date) {
        var next: [UsageProviderID: UsageSnapshot] = [:]
        for provider in providers where isEnabled(provider.id) {
            // Kept with no windows when every window has reset since, if we know when the numbers were taken.
            if let snapshot = provider.snapshot(now: now)?.current(at: now), !snapshot.windows.isEmpty || snapshot.fetchedAt != nil {
                next[provider.id] = snapshot
            }
        }
        if next != snapshots { snapshots = next }
        checkThresholds(now: now)
    }

    /// The providers the usage card lists: the enabled ones that have data. When none has data yet, every enabled
    /// one (each shows `not available`), so turning usage on never shows an empty card.
    var shownProviders: [UsageProviderID] {
        let enabled = UsageProviderID.allCases.filter(isEnabled)
        let withData = enabled.filter { snapshots[$0] != nil }
        return withData.isEmpty ? enabled : withData
    }

    /// The fullest window across providers (the collapsed notch's usage ring).
    var mostCritical: (provider: UsageProviderID, window: UsageWindow)? {
        snapshots.values.compactMap { s in s.fullest.map { (s.provider, $0) } }
            .max { $0.window.usedPercent < $1.window.usedPercent }
    }

    private func checkThresholds(now: Date) {
        var live: Set<String> = []
        for snapshot in snapshots.values.sorted(by: { $0.provider.rawValue < $1.provider.rawValue }) {
            for window in snapshot.windows {
                let key = "\(snapshot.provider.rawValue)|\(window.label)|\(Int(window.resetsAt?.timeIntervalSince1970 ?? 0) / 60)"
                live.insert(key)
                guard let crossed = Self.thresholds.last(where: { window.usedPercent >= Double($0) }),
                      crossed > (fired[key] ?? 0) else { continue }
                fired[key] = crossed
                let alert = UsageAlert(provider: snapshot.provider, window: window, threshold: crossed, at: now)
                alerts = Array((alerts + [alert]).suffix(20))
                onAlert?(alert)
            }
        }
        fired = fired.filter { live.contains($0.key) }
    }

    // MARK: Previews

    /// Replaces the snapshots without reading any file (`NotchPreview`). Fires no alerts.
    func showPreview(_ snapshots: [UsageSnapshot]) {
        self.snapshots = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.provider, $0) })
    }
}
