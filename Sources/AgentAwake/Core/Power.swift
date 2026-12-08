import AppKit
import IOKit
import IOKit.ps

/// Wraps `pmset disablesleep`, which is the only switch that also keeps the Mac awake with the lid closed.
enum Pmset {
    static let sudoersPath = "/etc/sudoers.d/agentawake"

    static func isSleepDisabled() -> Bool {
        for line in run("/usr/bin/pmset", ["-g"]).output.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.first == "SleepDisabled" { return parts.last == "1" }
        }
        return false
    }

    /// Needs the sudoers rule from `installPermission()`; `-n` makes sudo fail instead of prompting.
    static func setSleepDisabled(_ disabled: Bool) -> Bool {
        run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"]).status == 0
    }

    static func hasPermission() -> Bool {
        run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"]).status == 0
    }

    /// Installs a sudoers rule that allows exactly `pmset -a disablesleep 0|1` without a password.
    /// Asks for the admin password once via the standard macOS dialog. Returns an error message on failure.
    static func installPermission() -> String? {
        let rule = "\(NSUserName()) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("agentawake.sudoers")
        do { try rule.write(to: tmp, atomically: true, encoding: .utf8) } catch { return error.localizedDescription }
        let cmd = "/usr/sbin/visudo -cf '\(tmp.path)' && /usr/bin/install -m 0440 -o root -g wheel '\(tmp.path)' \(sudoersPath)"
        var err: NSDictionary?
        NSAppleScript(source: "do shell script \"\(cmd)\" with administrator privileges")?.executeAndReturnError(&err)
        try? FileManager.default.removeItem(at: tmp)
        return err.map { ($0[NSAppleScript.errorMessage] as? String) ?? "sudoers install failed" }
    }

    @discardableResult
    private static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

struct BatteryStatus: Equatable {
    var onBattery: Bool
    var percent: Int
}

/// Everything `SleepGuard` needs from the machine, behind one seam so tests never run `pmset` or read the battery.
protocol PowerSystem {
    func isSleepDisabled() -> Bool
    func setSleepDisabled(_ disabled: Bool) -> Bool
    func hasPermission() -> Bool
    /// Returns an error message on failure.
    func installPermission() -> String?
    func battery() -> BatteryStatus
    /// Whether the lid is closed; `nil` when it can't be read (desktop Macs).
    func lidClosed() -> Bool?
}

struct LivePowerSystem: PowerSystem {
    func isSleepDisabled() -> Bool { Pmset.isSleepDisabled() }
    func setSleepDisabled(_ disabled: Bool) -> Bool { Pmset.setSleepDisabled(disabled) }
    func hasPermission() -> Bool { Pmset.hasPermission() }
    func installPermission() -> String? { Pmset.installPermission() }
    func battery() -> BatteryStatus {
        let s = Battery.status()
        return BatteryStatus(onBattery: s.onBattery, percent: s.percent)
    }
    func lidClosed() -> Bool? { Clamshell.isClosed() }
}

/// `AppleClamshellState` on `IOPMrootDomain` (phase-0-spike.md §7).
enum Clamshell {
    static func isClosed() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }
}

enum Battery {
    static func status() -> (onBattery: Bool, percent: Int) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (false, 100) }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cap = d[kIOPSCurrentCapacityKey] as? Int ?? 100
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            return (d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue, max > 0 ? cap * 100 / max : cap)
        }
        return (false, 100)
    }
}
