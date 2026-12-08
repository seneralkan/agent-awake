import ServiceManagement
import SwiftUI

enum HeroState { case working, waiting, idle, paused, battery }

extension SleepGuard {
    var heroState: HeroState {
        if !enabled { return .paused }
        if batteryBlocked { return .battery }
        if sleepDisabled { return .working }
        return monitor.agents.isEmpty ? .idle : .waiting
    }
}

// MARK: - Panel

/// The menu bar panel (design.md §11): hero, sessions, usage, setup, settings.
struct PanelView: View {
    @Bindable var guardian: SleepGuard
    /// Shared with the notch: sessions, cells, usage and the clock the cells are read at.
    let model: NotchModel
    @Bindable var notch: NotchSettings
    /// The screen's visible height: past it, the panel scrolls instead of running off screen.
    var maxHeight: CGFloat = .infinity
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var lang: Language { guardian.language }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(.vertical, showsIndicators: false) { content }
        }
        .frame(width: 340)
        .frame(maxHeight: maxHeight)
        .background(Theme.page)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        .environment(\.layoutDirection, lang.layoutDirection)
        .preferredColorScheme(.dark)
        .animation(model.isStatic ? nil : Motion.ease(Motion.feedback), value: guardian.heroState)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            HeroView(guardian: guardian, model: model)
            if let error = guardian.lastError { ErrorBanner(text: message(for: error)) }
            if !guardian.hasPermission || !guardian.monitor.hooksInstalled { SetupCard(guardian: guardian) }
            SessionsCard(model: model, notch: notch)
            if let usage = model.usage, UsageProviderID.allCases.contains(where: usage.isEnabled) {
                CollapsibleCard(title: lang.t(.usageSection), open: open(.usage), spacing: 8) {
                    if let fullest = usage.mostCritical {
                        let percent = fullest.window.usedPercent
                        Text("\(fullest.provider.displayName) \(Int(percent.rounded()))%".ltrIsolated)
                            .font(Typo(lang: lang).mono(11))
                            .foregroundStyle(Theme.usage(percent))
                            .monospacedDigit()
                    }
                } content: {
                    UsageCard(usage: usage, typo: Typo(lang: lang), now: model.now, onTurnOn: {}, inset: 0, chrome: false)
                }
            }
            CollapsibleCard(title: lang.t(.settingsSection), open: open(.settings), spacing: 4) {
                EmptyView()
            } content: {
                SettingsCard(guardian: guardian, model: model, notch: notch, launchAtLogin: $launchAtLogin)
            }
            footer
        }
        .padding(16)
    }

    private func open(_ section: NotchSettings.PanelSection) -> Binding<Bool> {
        Binding(get: { notch.openSections.contains(section) }, set: { _ in notch.toggle(section) })
    }

    private var footer: some View {
        HStack {
            Text("AgentAwake \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .monospacedDigit()
            Spacer()
            Button(lang.t(.quit)) { NSApp.terminate(nil) }
                .buttonStyle(GhostButton(typo: Typo(lang: lang)))
                .keyboardShortcut("q")
        }
    }

    private func message(for error: GuardError) -> String {
        switch error {
        case .permissionNeeded: lang.t(.permissionNeeded)
        case .pmsetFailed: lang.t(.pmsetFailed)
        case .installFailed(let detail): detail
        }
    }
}

// MARK: - Hero

/// Title and the awake line, led by the hero cell: ink white while blocking sleep, amber while a session needs you,
/// red at the battery floor, an outline when idle or paused. The main switch sits at its end, so it stays in reach
/// while the settings card is closed.
struct HeroView: View {
    @Bindable var guardian: SleepGuard
    let model: NotchModel

    private var lang: Language { guardian.language }

    var body: some View {
        let status = guardian.awakeStatus
        let needs = model.monitor.needsYou
        HStack(alignment: .center, spacing: 12) {
            AwakeCell(cell: status.cell, size: 10)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text(title(needs))
                    .font(Typo(lang: lang).sans(16, .medium))
                    .foregroundStyle(Theme.text)
                Text(subtitle(needs, status))
                    .font(Typo(lang: lang).sans(12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $guardian.enabled)
                .accentSwitch()
                .accessibilityLabel(lang.t(.toggle))
                .help(lang.t(.toggle))
        }
    }

    private func title(_ needs: [AgentSession]) -> String {
        if guardian.enabled, !needs.isEmpty {
            return needs.count == 1 ? lang.t(.oneAgentNeedsYou) : lang.f(.agentsNeedYou, needs.count)
        }
        switch guardian.heroState {
        case .working: return lang.t(.heroWorking)
        case .waiting: return lang.t(.heroWaiting)
        case .idle: return lang.t(.heroIdle)
        case .paused: return lang.t(.heroPaused)
        case .battery: return lang.t(.batteryLow)
        }
    }

    private func subtitle(_ needs: [AgentSession], _ status: AwakeStatus) -> String {
        if guardian.enabled, let first = needs.first {
            return "\(first.displayTitle.isolated) · \(lang.t(first.state.wordKey))"
        }
        return status.line(lang)
    }
}

// MARK: - Sessions

/// The same rows as the notch, with a 6-cell strip; up to 5, then `+N more`. Closed, the header keeps the count,
/// led by an amber cell while a session needs you.
struct SessionsCard: View {
    let model: NotchModel
    @Bindable var notch: NotchSettings
    @State private var hovered: String?

    private var lang: Language { model.language }

    var body: some View {
        let sessions = model.listSessions
        let open = Binding(get: { notch.openSections.contains(.sessions) }, set: { _ in notch.toggle(.sessions) })
        CollapsibleCard(title: lang.t(.sessionsSection), open: open, spacing: 4) {
            if !sessions.isEmpty {
                HStack(spacing: 6) {
                    if !model.monitor.needsYou.isEmpty { AwakeCell(cell: .needsYou, size: 6) }
                    Text("\(sessions.count)")
                        .font(model.typo.mono(11))
                        .foregroundStyle(Theme.secondary)
                        .monospacedDigit()
                }
            }
        } content: {
            rows(sessions)
        }
    }

    @ViewBuilder private func rows(_ sessions: [AgentSession]) -> some View {
        Group {
            if sessions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t(.noSessions))
                        .font(model.typo.sans(12))
                        .foregroundStyle(Theme.secondary)
                    Text(lang.t(.noSessionsNote))
                        .font(model.typo.sans(12))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(sessions.prefix(NotchLayout.panelRowCap), id: \.id) { session in
                        SessionRowView(session: session, cells: model.cells(session), model: model, columns: 6,
                                       hovered: hovered == session.id, compact: true)
                            .onHover { inside in hovered = inside ? session.id : (hovered == session.id ? nil : hovered) }
                            .onTapGesture { model.onFocus(session) }
                    }
                    if sessions.count > NotchLayout.panelRowCap {
                        MoreLine(model: model, count: sessions.count - NotchLayout.panelRowCap)
                    }
                }
                .padding(.horizontal, -8)
            }
        }
    }
}

/// A card whose section label opens and closes it (Sessions, Usage, Settings). Closed, the header shows a one-line
/// summary instead of the body. The state is remembered across launches (`NotchSettings.openSections`).
struct CollapsibleCard<Summary: View, Content: View>: View {
    let title: String
    @Binding var open: Bool
    /// Space between the header and the body.
    var spacing: CGFloat
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    SectionLabel(text: title)
                    Spacer(minLength: 8)
                    if !open { summary() }
                    Image(systemName: open ? "chevron.down" : "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(hovered ? Theme.secondary : Theme.muted)
                        .frame(width: 12)
                }
                .frame(minHeight: 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityAddTraits(.isHeader)
            if open { content() }
        }
        .card()
    }
}

// MARK: - Setup

struct SetupCard: View {
    let guardian: SleepGuard
    private var lang: Language { guardian.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: lang.t(.setupSection))
            SetupStep(number: 1, done: guardian.hasPermission,
                      title: lang.t(.stepPermission), subtitle: lang.t(.stepPermissionSub),
                      button: lang.t(.setupButton)) { guardian.installPermission() }
            SetupStep(number: 2, done: guardian.monitor.hooksInstalled,
                      title: lang.t(.stepHooks), subtitle: lang.t(.stepHooksSub),
                      button: lang.t(.setupButton)) { guardian.installHooks() }
        }
        .card()
    }
}

struct SetupStep: View {
    let number: Int
    let done: Bool
    let title: String
    let subtitle: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if done {
                    Circle().fill(Theme.positive)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.page)
                } else {
                    Circle().stroke(Theme.stroke, lineWidth: 1)
                    Text("\(number)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(done ? Theme.secondary : Theme.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            if !done { Button(button, action: action).buttonStyle(PrimaryButton()) }
        }
    }
}

// MARK: - Settings

struct SettingsCard: View {
    @Bindable var guardian: SleepGuard
    let model: NotchModel
    @Bindable var notch: NotchSettings
    @Binding var launchAtLogin: Bool
    @State private var usageOpen = false
    private var lang: Language { guardian.language }
    private var typo: Typo { Typo(lang: lang) }

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(icon: "menubar.rectangle", title: lang.t(.showInNotch), typo: typo) {
                Toggle("", isOn: $notch.showInNotch).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "display", title: lang.t(.screensWithoutNotch), typo: typo) {
                SegmentPicker(options: NotchSettings.NoNotchMode.allCases, selection: $notch.noNotchMode, mono: false) { mode in
                    lang.t(mode == .pill ? .pillOption : .menuBarOnly)
                }
            }
            RowDivider()
            SettingRow(icon: "widget.small", title: lang.t(.desktopWidget), typo: typo) {
                SegmentPicker(options: [nil] + DesktopWidgetSize.allCases.map(Optional.some), selection: $notch.desktopWidget,
                              mono: false) { size in
                    switch size {
                    case nil: lang.t(.widgetOff)
                    case .small: lang.t(.widgetS)
                    case .medium: lang.t(.widgetM)
                    case .large: lang.t(.widgetL)
                    }
                }
            }
            RowDivider()
            SettingRow(icon: batteryIcon, title: lang.t(.batteryFloor), typo: typo,
                       detail: guardian.onBattery ? "\(guardian.batteryPercent)%" : nil) {
                SegmentPicker(options: SleepGuard.batteryFloorOptions, selection: $guardian.batteryFloor, mono: true) { "\($0)%" }
            }
            RowDivider()
            SettingRow(icon: "bell", title: lang.t(.notifications), typo: typo) {
                Toggle("", isOn: $guardian.notificationsEnabled).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "power", title: lang.t(.launchAtLogin), typo: typo) {
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: { on in
                        try? (on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister())
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                )).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "globe", title: lang.t(.language), typo: typo) {
                Menu {
                    ForEach(Language.allCases) { option in
                        Button(option.nativeName) { guardian.language = option }
                    }
                } label: {
                    Text(lang.nativeName)
                        .font(typo.sans(12))
                        .foregroundStyle(Theme.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            RowDivider()
            SettingRow(icon: "gauge.with.dots.needle.33percent", title: lang.t(.usageTracking), typo: typo) {
                Image(systemName: usageOpen ? "chevron.down" : "chevron.forward")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Motion.ease(Motion.feedback)) { usageOpen.toggle() } }
            if usageOpen, let usage = model.usage {
                ForEach(UsageProviderID.allCases, id: \.self) { provider in
                    SettingRow(icon: nil, title: lang.t(provider.settingTitle), typo: typo, note: lang.t(provider.settingNote)) {
                        Toggle("", isOn: Binding(get: { usage.isEnabled(provider) },
                                                 set: { usage.setEnabled(provider, $0) })).accentSwitch()
                    }
                }
            }
            RowDivider()
            SettingRow(icon: "checkmark.shield", title: lang.t(.codexHook), typo: typo, note: lang.t(.codexHookNote)) {
                Toggle("", isOn: Binding(get: { guardian.monitor.codexHookInstalled },
                                         set: { guardian.setCodexHook($0) })).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "clock.arrow.circlepath", title: lang.t(.clearHistory), typo: typo, note: lang.t(.clearHistoryNote)) {
                Button(lang.t(.clearButton)) { guardian.monitor.timeline.clear() }
                    .buttonStyle(GhostButton(typo: typo))
            }
        }
        .padding(.bottom, -4)
    }

    private var batteryIcon: String {
        guard guardian.onBattery else { return "battery.100.bolt" }
        switch guardian.batteryPercent {
        case ..<25: return "battery.25"
        case ..<50: return "battery.50"
        case ..<75: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// One 20pt leading cell for every settings row (design.md §11), the title (and a note), the control at the end.
struct SettingRow<Accessory: View>: View {
    let icon: String?
    let title: String
    let typo: Typo
    var detail: String? = nil
    var note: String? = nil
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Theme.muted)
                } else {
                    Color.clear
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(typo.sans(12))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    if let detail {
                        Text(detail.ltrIsolated)
                            .font(typo.mono(11))
                            .foregroundStyle(Theme.secondary)
                            .monospacedDigit()
                    }
                }
                if let note {
                    Text(note)
                        .font(typo.sans(11))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 8)
    }
}

/// Segmented choice (battery floor, screens without a notch). Selected segment in amber: the user's choice.
struct SegmentPicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    /// SF Mono for figures (`20%`); words use the system font.
    var mono: Bool
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { value in
                Text(label(value))
                    .font(mono ? .system(size: 11, weight: .medium, design: .monospaced) : .system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(value == selection ? Theme.onAccent : Theme.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        if value == selection {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Motion.ease(Motion.feedback)) { selection = value }
                    }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}

extension UsageProviderID {
    /// `Claude usage` and its note in the `Usage tracking` list.
    var settingTitle: L10nKey {
        switch self {
        case .claude: .claudeUsage
        case .codex: .codexUsage
        case .cursor: .cursorUsage
        }
    }

    var settingNote: L10nKey {
        switch self {
        case .claude: .claudeUsageNote
        case .codex: .codexUsageNote
        case .cursor: .cursorUsageNote
        }
    }
}

// MARK: - Small pieces

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.muted)
    }
}

struct ErrorBanner: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Theme.danger)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.danger.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.danger.opacity(0.25), lineWidth: 1))
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.stroke)
            .frame(height: 1)
            .padding(.leading, 30)
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent.opacity(configuration.isPressed ? 0.75 : 1))
            )
    }
}

/// The switch, drawn so its state is visible everywhere (the system switch ignores `.tint` off screen): amber track
/// when on (the user's choice), `raised` when off.
struct AccentSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Capsule()
            .fill(on ? Theme.accent : Theme.raised)
            .overlay(Capsule().stroke(on ? Color.clear : Theme.stroke, lineWidth: 1))
            .overlay(alignment: on ? .trailing : .leading) {
                Circle()
                    .fill(on ? Theme.text : Theme.secondary)
                    .frame(width: 14, height: 14)
                    .padding(2)
            }
            .frame(width: 32, height: 18)
            .contentShape(Capsule())
            .onTapGesture { withAnimation(Motion.ease(Motion.feedback)) { configuration.isOn.toggle() } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(on ? "1" : "0")
    }
}

struct GhostButton: ButtonStyle {
    var typo = Typo(lang: .en)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(typo.sans(12, .medium))
            .foregroundStyle(configuration.isPressed ? Theme.muted : Theme.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 1)
            )
    }
}

extension View {
    func card() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    func accentSwitch() -> some View {
        toggleStyle(AccentSwitchStyle()).labelsHidden()
    }
}
