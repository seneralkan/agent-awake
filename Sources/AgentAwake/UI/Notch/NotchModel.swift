import AppKit
import Observation

/// Notch settings (design.md §8, §9): stored in user defaults, read live by the panel and the notch.
@Observable
@MainActor
final class NotchSettings {
    enum NoNotchMode: String, CaseIterable { case pill, menuBarOnly }

    /// `Show agents in the notch`. Off: no notch and no pill, the menu bar item only.
    var showInNotch: Bool {
        didSet { defaults.set(showInNotch, forKey: Self.showKey) }
    }
    /// `Screens without a notch`: `Pill` or `Menu bar only`.
    var noNotchMode: NoNotchMode {
        didSet { defaults.set(noNotchMode.rawValue, forKey: Self.noNotchKey) }
    }

    /// `Desktop widget`: off (nil), or the size of the panel on the desktop (Phase 6). Off by default.
    var desktopWidget: DesktopWidgetSize? {
        didSet {
            if let desktopWidget { defaults.set(desktopWidget.rawValue, forKey: Self.desktopKey) }
            else { defaults.removeObject(forKey: Self.desktopKey) }
        }
    }

    /// A collapsible card of the menu bar panel.
    enum PanelSection: String, CaseIterable { case sessions, usage, settings }
    /// The panel cards that are open. Only `Sessions` is open at first, so the panel stays short.
    var openSections: Set<PanelSection> {
        didSet { defaults.set(openSections.map(\.rawValue).sorted(), forKey: Self.sectionsKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    static let showKey = "notch.show", noNotchKey = "notch.withoutNotch", pillKey = "notch.pill.",
               sectionsKey = "panel.openSections", desktopKey = "desktop.size", desktopOriginKey = "desktop.origin.",
               desktopDisplayKey = "desktop.display"
    static let defaultOpenSections: Set<PanelSection> = [.sessions]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        showInNotch = defaults.object(forKey: Self.showKey) as? Bool ?? true
        noNotchMode = defaults.string(forKey: Self.noNotchKey).flatMap(NoNotchMode.init(rawValue:)) ?? .pill
        desktopWidget = defaults.string(forKey: Self.desktopKey).flatMap(DesktopWidgetSize.init(rawValue:))
        openSections = defaults.stringArray(forKey: Self.sectionsKey).map { Set($0.compactMap(PanelSection.init)) }
            ?? Self.defaultOpenSections
    }

    func toggle(_ section: PanelSection) {
        if openSections.contains(section) { openSections.remove(section) } else { openSections.insert(section) }
    }

    /// The pill's offset from its default spot on one display (by `CGDirectDisplayID`).
    func pillOffset(display: UInt32) -> CGSize {
        guard let pair = defaults.array(forKey: Self.pillKey + "\(display)") as? [Double], pair.count == 2 else { return .zero }
        return CGSize(width: pair[0], height: pair[1])
    }

    func setPillOffset(_ offset: CGSize, display: UInt32) {
        if offset == .zero {
            defaults.removeObject(forKey: Self.pillKey + "\(display)")
        } else {
            defaults.set([Double(offset.width), Double(offset.height)], forKey: Self.pillKey + "\(display)")
        }
    }

    /// The desktop widget's top-left on one display, as an offset from the screen's top-left corner (x right, y down).
    /// Nil: the default spot (top right of the visible frame).
    func desktopOffset(display: UInt32) -> CGPoint? {
        guard let pair = defaults.array(forKey: Self.desktopOriginKey + "\(display)") as? [Double], pair.count == 2 else { return nil }
        return CGPoint(x: pair[0], y: pair[1])
    }

    func setDesktopOffset(_ offset: CGPoint?, display: UInt32) {
        if let offset {
            defaults.set([Double(offset.x), Double(offset.y)], forKey: Self.desktopOriginKey + "\(display)")
        } else {
            defaults.removeObject(forKey: Self.desktopOriginKey + "\(display)")
        }
    }

    /// The display the desktop widget was last placed on (by dragging it there). Nil: the main screen.
    var desktopDisplay: UInt32? {
        get { (defaults.object(forKey: Self.desktopDisplayKey) as? NSNumber)?.uint32Value }
        set {
            if let newValue { defaults.set(NSNumber(value: newValue), forKey: Self.desktopDisplayKey) }
            else { defaults.removeObject(forKey: Self.desktopDisplayKey) }
        }
    }
}

/// The desktop widget's sizes, named after the WidgetKit families.
enum DesktopWidgetSize: String, CaseIterable, Sendable { case small, medium, large }

/// What every notch surface (notch window, pill window, off-screen renders) reads: the sessions, cells, usage,
/// awake status and the current live activity. Interaction state (hover, expanded) lives in `NotchSurface`.
@Observable
@MainActor
final class NotchModel {
    let monitor: AgentMonitor
    let usage: UsageService?
    @ObservationIgnored let guardian: SleepGuard?
    /// Fixed language (renders); otherwise the guard's.
    var languageOverride: Language?
    /// Fixed power state for renders without a guard.
    var awakeOverride: AwakeStatus?

    /// The clock the cells and durations are read at. Advanced by the minute timer and on every update; fixed in
    /// renders and `--demo-notch`.
    var now: Date
    /// No animations: renders, Reduce Motion for cells, and while drawing is paused.
    var animationsEnabled = true
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    /// Off-screen render: content appears in its final state, nothing animates in.
    let isStatic: Bool

    /// The live activity being shown (`LiveActivityQueue.current`).
    var live: LiveActivity?

    @ObservationIgnored var onOpenSettings: () -> Void = {}
    @ObservationIgnored var onFocus: (AgentSession) -> Void = { _ in }

    init(monitor: AgentMonitor, usage: UsageService?, guardian: SleepGuard?, now: Date = Date(), isStatic: Bool = false) {
        self.monitor = monitor
        self.usage = usage
        self.guardian = guardian
        self.now = now
        self.isStatic = isStatic
        if isStatic { animationsEnabled = false }
    }

    var language: Language { languageOverride ?? guardian?.language ?? .en }
    var typo: Typo { Typo(lang: language) }
    var minute: Int { ActivityTimeline.minute(now) }
    var timeline: ActivityTimeline { monitor.timeline }

    var notchSessions: [AgentSession] { monitor.notchSessions }
    var listSessions: [AgentSession] { NotchRows.list(notchSessions: monitor.notchSessions, all: monitor.sessions) }
    var collapsed: NotchRows.Collapsed { NotchRows.collapsed(monitor.notchSessions, now: now) }

    func cells(_ session: AgentSession) -> [ActivityTimeline.Cell] { timeline.cells(for: session, now: now) }

    var awakeStatus: AwakeStatus {
        if let awakeOverride { return awakeOverride }
        if let guardian { return guardian.awakeStatus }
        let counts = AwakeStatus.counts(monitor.sessions)
        return AwakeStatus(working: counts.working, needsYou: counts.needsYou)
    }

    /// The collapsed ring: the fullest window across providers, or nil (right wing empty).
    var mostCritical: (provider: UsageProviderID, window: UsageWindow)? { usage?.mostCritical }

    /// Windows per enabled provider, for the usage card's height. Empty: usage off.
    var usageBlocks: [Int] {
        guard let usage else { return [] }
        return usage.shownProviders.map { max(usage.snapshots[$0]?.windows.count ?? 1, 1) }
    }

    /// Cell animations: off in renders, while paused, and with Reduce Motion.
    var cellAnimations: Bool { animationsEnabled && !reduceMotion }
}

/// How one window is showing the notch: hidden, collapsed, peek or expanded.
@Observable
@MainActor
final class NotchSurface {
    enum Mode: Equatable { case collapsed, peek, expanded }

    var mode: Mode = .collapsed
    /// Something is drawn (sessions active or a live activity). False: the shape shrinks into the hardware notch.
    var shown = false
    /// Row under the pointer or selected with the arrow keys (peek and expanded lists).
    var hoveredRow: Int?
    /// Week heatmap cell under the pointer: (day index oldest first, hour).
    var hoveredHour: WeekHover?

    struct WeekHover: Equatable { var day: Int, hour: Int }

    init(mode: Mode = .collapsed, shown: Bool = false) {
        self.mode = mode
        self.shown = shown
    }
}
