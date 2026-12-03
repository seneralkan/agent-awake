import ServiceManagement
import SwiftUI

// MARK: - Theme (quiet night-shift panel — ink neutrals, one amber status accent)

enum Theme {
    /// Page / panel fill (ink ramp).
    static let page = Color(hex: 0x0B0D14)
    /// Raised card surface.
    static let card = Color(hex: 0x11141C)
    /// Active control / selected chip.
    static let raised = Color(hex: 0x1A1E28)
    /// Hairline borders.
    static let stroke = Color.white.opacity(0.08)
    /// Primary text.
    static let text = Color(hex: 0xEEF0F5)
    /// Secondary text.
    static let secondary = Color(hex: 0xA3A9B8)
    /// Muted text and icons.
    static let muted = Color(hex: 0x7A8296)
    /// Single accent — status light / primary selection.
    static let accent = Color(hex: 0xE0A84A)
    /// Dark ink on accent fills.
    static let onAccent = Color(hex: 0x1A1408)
    /// Semantic: error / battery.
    static let danger = Color(hex: 0xE5484D)
    /// Semantic: done / positive (toned down).
    static let positive = Color(hex: 0x4CC38A)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum HeroState { case working, waiting, idle, paused, battery }

extension SleepGuard {
    var heroState: HeroState {
        if !enabled { return .paused }
        if batteryBlocked { return .battery }
        if sleepDisabled { return .working }
        return agents.isEmpty ? .idle : .waiting
    }
}

extension HeroState {
    var statusColor: Color {
        switch self {
        case .working: Theme.accent
        case .waiting: Theme.secondary
        case .idle: Theme.muted
        case .paused: Theme.muted
        case .battery: Theme.danger
        }
    }
}

// MARK: - Panel

struct PanelView: View {
    @ObservedObject var guardian: SleepGuard
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var lang: Language { guardian.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HeroView(state: guardian.heroState, lang: lang)
            if let error = guardian.lastError { ErrorBanner(text: message(for: error)) }
            AgentsPanel(guardian: guardian)
            if !guardian.hasPermission || !guardian.hooksInstalled { SetupCard(guardian: guardian) }
            SettingsCard(guardian: guardian, launchAtLogin: $launchAtLogin)
            footer
        }
        .padding(16)
        .frame(width: 340)
        .background(Theme.page)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        .environment(\.layoutDirection, lang.layoutDirection)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.18), value: guardian.heroState)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private var footer: some View {
        HStack {
            Text("AgentAwake \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .monospacedDigit()
            Spacer()
            Button(lang.t(.quit)) { NSApp.terminate(nil) }
                .buttonStyle(GhostButton())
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

struct HeroView: View {
    let state: HeroState
    let lang: Language

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            StatusLight(color: state.statusColor, filled: state != .idle)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch state {
        case .working: lang.t(.heroWorking)
        case .waiting: lang.t(.heroWaiting)
        case .idle: lang.t(.heroIdle)
        case .paused: lang.t(.heroPaused)
        case .battery: lang.t(.batteryLow)
        }
    }

    private var subtitle: String {
        switch state {
        case .working: lang.t(.heroWorkingSub)
        case .waiting: lang.t(.heroWaitingSub)
        case .idle: lang.t(.heroIdleSub)
        case .paused: lang.t(.heroPausedSub)
        case .battery: lang.t(.heroBatterySub)
        }
    }
}

/// Signature detail: a flat status light — on or off, no glow, no pulse.
struct StatusLight: View {
    let color: Color
    var filled: Bool = true

    var body: some View {
        Group {
            if filled {
                Circle().fill(color)
            } else {
                Circle().stroke(color, lineWidth: 1.5)
            }
        }
        .frame(width: 10, height: 10)
        .frame(width: 28, height: 28)
        .background(Circle().fill(Theme.raised))
        .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
    }
}

// MARK: - Live agents

struct AgentsPanel: View {
    @ObservedObject var guardian: SleepGuard

    private var lang: Language { guardian.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: lang.t(.agentsSection))
            if guardian.agents.isEmpty {
                Text(lang.t(.noAgents))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 2) {
                    ForEach(guardian.agents.keys.sorted(), id: \.self) { name in
                        row(name: name, count: guardian.agents[name] ?? 0)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    @ViewBuilder
    private func row(name: String, count: Int) -> some View {
        let workingCount: Int? = {
            switch name {
            case "claude" where guardian.hooksInstalled: return guardian.claudeWorking
            case "cursor": return guardian.cursorWorking
            default: return nil
            }
        }()
        let working = workingCount.map { $0 > 0 } ?? true
        HStack(spacing: 10) {
            Circle()
                .fill(working ? Theme.accent : Theme.muted)
                .frame(width: 7, height: 7)
            Text(name)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Text(workingCount.map { "\(lang.t(.openCount, count)) · \(lang.t(.workingCount, $0))" }
                 ?? lang.t(.runningCount, count))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }
}

// MARK: - Setup

struct SetupCard: View {
    @ObservedObject var guardian: SleepGuard
    private var lang: Language { guardian.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: lang.t(.setupSection))
            SetupStep(number: 1, done: guardian.hasPermission,
                      title: lang.t(.stepPermission), subtitle: lang.t(.stepPermissionSub),
                      button: lang.t(.setupButton)) { guardian.installPermission() }
            SetupStep(number: 2, done: guardian.hooksInstalled,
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
    @ObservedObject var guardian: SleepGuard
    @Binding var launchAtLogin: Bool
    private var lang: Language { guardian.language }

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(icon: "moon.zzz", title: lang.t(.toggle)) {
                Toggle("", isOn: $guardian.enabled).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: batteryIcon, title: lang.t(.batteryFloor),
                       detail: guardian.onBattery ? "\(guardian.batteryPercent)%" : nil) {
                SegmentPicker(options: SleepGuard.batteryFloorOptions, selection: $guardian.batteryFloor)
            }
            RowDivider()
            SettingRow(icon: "bell", title: lang.t(.notifications)) {
                Toggle("", isOn: $guardian.notificationsEnabled).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "power", title: lang.t(.launchAtLogin)) {
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: { on in
                        try? (on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister())
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                )).accentSwitch()
            }
            RowDivider()
            SettingRow(icon: "globe", title: lang.t(.language)) {
                Menu {
                    ForEach(Language.allCases) { option in
                        Button(option.nativeName) { guardian.language = option }
                    }
                } label: {
                    Text(lang.nativeName)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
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

struct SettingRow<Accessory: View>: View {
    let icon: String
    let title: String
    var detail: String? = nil
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Theme.muted)
                .frame(width: 20, height: 20)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            if let detail {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 8)
    }
}

struct SegmentPicker: View {
    let options: [Int]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { value in
                Text("\(value)%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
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
                        withAnimation(.easeInOut(duration: 0.15)) { selection = value }
                    }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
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

struct GhostButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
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
        toggleStyle(.switch).tint(Theme.accent).labelsHidden().controlSize(.small)
    }
}
