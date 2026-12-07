import Foundation
import Observation

/// Power only: keeps `disablesleep` on while `AgentMonitor` reports an active session, plus a grace period,
/// unless paused or below the battery floor. Detection lives in `AgentMonitor` and its sources.
@Observable
@MainActor
final class SleepGuard {
    static let shared: SleepGuard = {
        let guardian = SleepGuard(monitor: .live())
        guardian.start()
        return guardian
    }()

    /// The detection side; the panel reads agent counts from here.
    let monitor: AgentMonitor
    private let defaults: UserDefaults
    private let power: PowerSystem
    private let notifier: Notifier
    private let now: () -> Date
    /// Keep sleep disabled this long after the last agent stops, so a quick follow-up prompt doesn't flip the setting.
    private let grace: TimeInterval = 60
    static let batteryFloorOptions = [10, 20, 30]

    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "enabled"); tick() }
    }
    var notificationsEnabled: Bool {
        didSet {
            defaults.set(notificationsEnabled, forKey: "notifications")
            if notificationsEnabled { notifier.requestPermission() }
        }
    }
    /// On battery below this percentage, sleep is allowed again so a closed laptop in a bag doesn't drain flat.
    var batteryFloor: Int {
        didSet { defaults.set(batteryFloor, forKey: "batteryFloor"); tick() }
    }
    private(set) var batteryPercent = 100
    private(set) var onBattery = false
    var language: Language {
        didSet { defaults.set(language.rawValue, forKey: "language") }
    }
    private(set) var sleepDisabled = false
    private(set) var hasPermission = false
    private(set) var batteryBlocked = false
    private(set) var lastError: GuardError?

    /// True only when this app turned sleep off, so a manual `pmset disablesleep 1` is never undone by us.
    /// Persisted so a crash while sleep is disabled gets cleaned up on the next launch.
    private var ownsSetting: Bool {
        get { defaults.bool(forKey: "ownsSetting") }
        set { defaults.set(newValue, forKey: "ownsSetting") }
    }
    @ObservationIgnored private var lastActive: Date?
    @ObservationIgnored private var timer: Timer?

    init(
        monitor: AgentMonitor,
        power: PowerSystem,
        defaults: UserDefaults,
        notifier: Notifier,
        now: @escaping () -> Date
    ) {
        self.monitor = monitor
        self.power = power
        self.defaults = defaults
        self.notifier = notifier
        self.now = now
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        notificationsEnabled = defaults.object(forKey: "notifications") as? Bool ?? true
        batteryFloor = defaults.object(forKey: "batteryFloor") as? Int ?? 20
        language = defaults.string(forKey: "language").flatMap(Language.init(rawValue:)) ?? .systemDefault
        hasPermission = power.hasPermission()
        if notificationsEnabled { notifier.requestPermission() }
    }

    /// The app's guard: real `pmset`, battery, defaults and notifications.
    convenience init(monitor: AgentMonitor) {
        self.init(monitor: monitor, power: LivePowerSystem(), defaults: .standard, notifier: .live, now: Date.init)
    }

    /// First tick, then the 5 s poll (which also refreshes `monitor`), and file watching for the notch.
    func start() {
        monitor.startWatching()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func tick() {
        let now = now()
        monitor.refresh(now: now)
        if monitor.isAnyActive { lastActive = now }

        let battery = power.battery()
        batteryPercent = battery.percent
        onBattery = battery.onBattery
        batteryBlocked = battery.onBattery && battery.percent < batteryFloor
        let recentlyActive = lastActive.map { now.timeIntervalSince($0) < grace } ?? false
        apply(wantDisabled: enabled && recentlyActive && !batteryBlocked)
        monitor.timeline.recordAwake(at: now, holdingSleep: sleepDisabled && ownsSetting, lidClosed: power.lidClosed())
    }

    private func apply(wantDisabled: Bool) {
        let actual = power.isSleepDisabled()
        sleepDisabled = actual
        // Sleep is on again (turned back by hand, or reset while we weren't running): we own nothing, so a later
        // manual `disablesleep 1` is never undone by a stale flag.
        if !actual && ownsSetting { ownsSetting = false }
        if wantDisabled && !actual {
            if set(true) { notify(.notifyBlocked) }
        } else if !wantDisabled && actual && ownsSetting {
            if set(false) { notify(batteryBlocked ? .notifyBattery : .notifyRestored) }
        }
    }

    @discardableResult
    private func set(_ disabled: Bool) -> Bool {
        if power.setSleepDisabled(disabled) {
            ownsSetting = disabled
            sleepDisabled = disabled
            lastError = nil
            return true
        }
        hasPermission = power.hasPermission()
        lastError = hasPermission ? .pmsetFailed : .permissionNeeded
        return false
    }

    private func notify(_ key: L10nKey) {
        if notificationsEnabled { notifier.post(language.t(key)) }
    }

    /// Called on quit: give sleep back if we took it, and write `activity.json`.
    func restore() {
        if ownsSetting && power.isSleepDisabled() { set(false) }
        monitor.timeline.save(now: now())
    }

    func installPermission() {
        lastError = power.installPermission().map(GuardError.installFailed)
        hasPermission = power.hasPermission()
        tick()
    }

    func installHooks() {
        lastError = monitor.installHooks().map(GuardError.installFailed)
        tick()
    }

    /// Turns the opt-in Codex `PermissionRequest` hook on or off.
    func setCodexHook(_ on: Bool) {
        lastError = monitor.setCodexHook(on).map(GuardError.installFailed)
    }

    /// The awake line's inputs (design.md §8).
    var awakeStatus: AwakeStatus {
        let counts = AwakeStatus.counts(monitor.sessions)
        return AwakeStatus(enabled: enabled, sleepDisabled: sleepDisabled, batteryBlocked: batteryBlocked,
                           onBattery: onBattery, batteryPercent: batteryPercent, batteryFloor: batteryFloor,
                           working: counts.working, needsYou: counts.needsYou)
    }

    // MARK: Previews

    /// Sets the power state shown by the panel and the notch without running `pmset` (screenshots and
    /// `--demo-notch`). Never call `tick()` on a preview guard: it would rescan the preview monitor.
    func showPreview(sleepDisabled: Bool, onBattery: Bool, batteryPercent: Int, hasPermission: Bool = true) {
        self.sleepDisabled = sleepDisabled
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.hasPermission = hasPermission
        batteryBlocked = onBattery && batteryPercent < batteryFloor
    }
}

enum GuardError: Equatable {
    case permissionNeeded, pmsetFailed
    /// Message from the macOS admin dialog or the file system (already localized by the system).
    case installFailed(String)
}
