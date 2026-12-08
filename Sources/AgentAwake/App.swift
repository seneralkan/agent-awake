import AppKit
import SwiftUI

@main
struct AgentAwakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // CLI mode for uninstallers: `AgentAwake --uninstall-hooks` removes the Claude Code and Codex hooks and exits.
        if CommandLine.arguments.contains("--uninstall-hooks") {
            let bridge = HookBridge.live
            if let error = bridge.uninstall() ?? bridge.uninstallCodexHook() {
                FileHandle.standardError.write(Data("AgentAwake: \(error)\n".utf8))
                exit(1)
            }
            print("AgentAwake: Claude Code and Codex hooks removed")
            exit(0)
        }
    }

    var body: some Scene {
        // The menu bar item and panel are owned by StatusController (see AppDelegate).
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusController: StatusController?
    private var notchController: NotchController?
    private var usage: UsageService?
    /// False in `--demo-notch`: nothing may touch `SleepGuard.shared` (it would start the real guard and `pmset`).
    private var live = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        // `AgentAwake --render-screenshot <dir>`: renders the notch states and the panel off-screen in every
        // language (README screenshots and visual checks without screen-recording permission), then quits.
        // Uses fixed demo data (`NotchPreview`), never the live agents or `pmset`.
        if let i = args.firstIndex(of: "--render-screenshot"), i + 1 < args.count {
            renderScreenshots(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `AgentAwake --demo-notch [collapsed|peek|expanded|needs-you]`: the live notch window with demo data, for
        // checking the real notch. No guard, no `pmset`, no hooks, no usage files.
        if let i = args.firstIndex(of: "--demo-notch") {
            startDemo(state: i + 1 < args.count ? args[i + 1] : "collapsed")
            return
        }
        // `AgentAwake --demo-desktop [small|medium|large]`: the desktop widget with the same demo data (notch off).
        if let i = args.firstIndex(of: "--demo-desktop") {
            let size = i + 1 < args.count ? DesktopWidgetSize(rawValue: args[i + 1]) : nil
            startDemo(state: "collapsed", desktop: size ?? .medium)
            return
        }
        live = true
        // v1 users: move the Claude Code hooks to the v2 event set (only if AgentAwake's hooks are installed).
        HookBridge.live.upgradeIfNeeded()
        let guardian = SleepGuard.shared
        let usage = UsageService.live()
        usage.start()
        self.usage = usage
        let settings = NotchSettings(defaults: .standard)
        let model = NotchModel(monitor: guardian.monitor, usage: usage, guardian: guardian)
        let status = StatusController(guardian: guardian, model: model, notch: settings)
        let notch = NotchController(model: model, settings: settings)
        model.onFocus = { HostAppFocus.focus($0) }
        model.onOpenSettings = { [weak notch, weak status] in
            notch?.collapseAll()
            status?.show()
        }
        usage.onAlert = { [weak notch] alert in notch?.push(.usage(alert)) }
        statusController = status
        notchController = notch
        notch.start()
    }

    private func startDemo(state: String, desktop: DesktopWidgetSize? = nil) {
        NSApp.setActivationPolicy(.accessory)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAwakeDemo-\(UUID().uuidString)")
        let (_, model, _) = PanelPreview.make(home: home, isStatic: false)
        // Notch settings from the demo's temp defaults would hide the notch if they said so; use fresh ones.
        let settings = NotchSettings(defaults: UserDefaults(suiteName: home.appendingPathComponent("notch").path)!)
        if let desktop {
            settings.showInNotch = false
            settings.desktopWidget = desktop
        }
        let notch = NotchController(model: model, settings: settings)
        notch.frozenClock = true
        model.onFocus = { HostAppFocus.focus($0) }
        model.onOpenSettings = { [weak notch] in notch?.collapseAll() }
        notchController = notch
        notch.start()
        let billing = model.monitor.notchSessions.first { $0.id == "claude:demo-billing" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            switch state {
            case "peek": notch.force(mode: .peek, live: nil)
            case "expanded": notch.force(mode: .expanded, live: nil)
            case "needs-you": notch.force(mode: .collapsed, live: billing.flatMap { LiveActivity.session($0, at: model.now) })
            default: break
            }
        }
    }

    private func renderScreenshots(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NotchSnapshot.renderAll(to: dir)
        PanelPreview.withDemo { guardian, model, settings in
            for lang in Language.allCases {
                guardian.language = lang
                let view = PanelView(guardian: guardian, model: model, notch: settings)
                let probe = NSHostingView(rootView: view)
                let size = probe.fittingSize
                guard let png = NotchSnapshot.png(AnyView(view), size: size) else { continue }
                try? png.write(to: dir.appendingPathComponent("panel-\(lang.rawValue).png"))
            }
            // Every card open, for checking the bodies the default render hides.
            guardian.language = .en
            settings.openSections = Set(NotchSettings.PanelSection.allCases)
            let open = PanelView(guardian: guardian, model: model, notch: settings)
            if let png = NotchSnapshot.png(AnyView(open), size: NSHostingView(rootView: open).fittingSize) {
                try? png.write(to: dir.appendingPathComponent("panel-en-open.png"))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard live else { return }
        usage?.stop()
        SleepGuard.shared.restore()
    }
}
