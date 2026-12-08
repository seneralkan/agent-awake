import Foundation

/// A fixed, fake panel state for `--render-screenshot` and `--demo-notch`: the `NotchPreview` sessions, usage and
/// week, on battery at 66% with sleep blocked.
///
/// Built through the same seams the tests use (in-memory monitor, in-memory power, temp defaults), so rendering
/// never reads the real agents, never runs `pmset`, and never writes the app's real defaults. Everything it writes
/// lives in one temp directory that is removed afterwards.
@MainActor
enum PanelPreview {
    /// Runs `body` with a demo guard, model and settings, then removes their temp files and defaults.
    static func withDemo(_ body: (SleepGuard, NotchModel, NotchSettings) -> Void) {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("AgentAwakePreview-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let (guardian, model, settings) = make(home: home, isStatic: true)
        body(guardian, model, settings)
    }

    /// The demo objects. Never call `tick()` or `start()` on the guard: it would rescan the in-memory monitor.
    static func make(home: URL, isStatic: Bool) -> (SleepGuard, NotchModel, NotchSettings) {
        let scene = NotchPreview.make()
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // An absolute suite path keeps the plist inside the temp home instead of ~/Library/Preferences.
        let defaults = UserDefaults(suiteName: home.appendingPathComponent("defaults").path)!
        defaults.set(20, forKey: "batteryFloor")
        defaults.set(false, forKey: "notifications")
        let guardian = SleepGuard(monitor: scene.monitor, power: PreviewPower(), defaults: defaults,
                                  notifier: Notifier(requestPermission: {}, post: { _ in }), now: { scene.now })
        guardian.showPreview(sleepDisabled: true, onBattery: true, batteryPercent: 66)
        let model = NotchModel(monitor: scene.monitor, usage: scene.usage, guardian: guardian, now: scene.now, isStatic: isStatic)
        return (guardian, model, NotchSettings(defaults: defaults))
    }
}

/// In-memory power state: permission granted, on battery at 66%.
private final class PreviewPower: PowerSystem {
    private var disabled = true
    func isSleepDisabled() -> Bool { disabled }
    func setSleepDisabled(_ disabled: Bool) -> Bool { self.disabled = disabled; return true }
    func hasPermission() -> Bool { true }
    func installPermission() -> String? { nil }
    func battery() -> BatteryStatus { BatteryStatus(onBattery: true, percent: 66) }
    func lidClosed() -> Bool? { nil }
}
