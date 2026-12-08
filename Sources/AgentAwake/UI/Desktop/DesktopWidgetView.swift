import SwiftUI

/// The desktop widget (Phase 6): the notch's live view on a black card that sits on the desktop. Small is a
/// glance (status, the minute grid, the fullest usage window); Medium is the session rows; Large is Expanded.
/// Everything is read from the same `NotchModel` as the notch, so both change in the same frame.
struct DesktopWidgetView: View {
    let model: NotchModel
    let surface: NotchSurface
    let size: DesktopWidgetSize

    static let radius: CGFloat = 20
    /// Medium shows this many rows, then `+N more`.
    static let mediumRowCap = 3

    var body: some View {
        let frame = DesktopWidgetGeometry.size(size, rows: model.listSessions.count, usageBlocks: model.usageBlocks)
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        Group {
            switch size {
            case .small: DesktopSmall(model: model)
            case .medium: DesktopMedium(model: model, surface: surface)
            case .large: ExpandedView(model: model, surface: surface)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .background(shape.fill(Theme.notch))
        .overlay(shape.stroke(Color(hex: 0xEEF0F5).opacity(model.increaseContrast ? 0.2 : 0.1), lineWidth: 1))
        .clipShape(shape)
        .environment(\.layoutDirection, model.language.layoutDirection)
        .preferredColorScheme(.dark)
    }

    /// The widget's headline: what needs attention first, else what the agents are doing.
    static func title(_ status: AwakeStatus, lang: Language) -> String {
        if !status.enabled { return lang.t(.heroPaused) }
        if status.needsYou > 0 { return status.needsYou == 1 ? lang.t(.oneAgentNeedsYou) : lang.f(.agentsNeedYou, status.needsYou) }
        if status.batteryBlocked { return lang.t(.batteryLow) }
        return status.working > 0 ? lang.t(.heroWorking) : lang.t(.heroIdle)
    }
}

/// The awake cell and the headline, on one line.
private struct DesktopHeadline: View {
    let model: NotchModel
    var trailing: AnyView? = nil
    /// Small wraps the headline onto a second line instead of truncating it.
    var lines = 1

    var body: some View {
        let status = model.awakeStatus
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            AwakeCell(cell: status.cell, size: 8)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
            Text(DesktopWidgetView.title(status, lang: model.language))
                .font(model.typo.sans(13, .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(lines)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: lines > 1)
            Spacer(minLength: 8)
            if let trailing { trailing }
        }
        .frame(minHeight: 20)
    }
}

// MARK: - Small

/// 176 × 176: headline · the minute grid of up to 3 sessions at a larger cell · the fullest usage window (or the
/// awake line when usage is off).
struct DesktopSmall: View {
    let model: NotchModel

    /// 12 columns fill the 144pt inside: 9pt cells, 3pt gaps.
    static let metrics = GridMetrics(cell: 9, gap: 3, radius: 2.25)
    static let rowCap = 3

    var body: some View {
        let visible = NotchRows.visible(model.notchSessions, now: model.now)
        let hidden = max(visible.count - Self.rowCap, 0)
        VStack(alignment: .leading, spacing: 0) {
            DesktopHeadline(model: model, trailing: hidden > 0 ? AnyView(
                Text("+\(hidden)".ltrIsolated)
                    .font(model.typo.mono(11))
                    .foregroundStyle(visible.dropFirst(Self.rowCap).contains { $0.rank == 0 } ? Theme.accent : Theme.secondary)
            ) : nil, lines: 2)
            Spacer(minLength: 0)
            if visible.isEmpty {
                Text(model.language.t(.noSessions))
                    .font(model.typo.sans(12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
            } else {
                grid(Array(visible.prefix(Self.rowCap)))
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(16)
    }

    private func grid(_ sessions: [AgentSession]) -> some View {
        let columns = ActivityTimeline.stripMinutes
        let rows = sessions.map { session in
            GridRow(id: session.id, cells: model.cells(session).suffix(columns).map { $0 }, dimmed: session.state == .done)
        }
        return ActivityGrid(rows: rows, columns: columns, metrics: Self.metrics, minute: model.minute,
                            animated: model.cellAnimations, increasedContrast: model.increaseContrast)
            .frame(width: Self.metrics.width(columns: columns), height: Self.metrics.height(rows: Self.rowCap))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NotchAccessibility.summary(sessions: NotchRows.visible(model.notchSessions, now: model.now),
                                                           cells: model.cells, now: model.now, usage: model.mostCritical,
                                                           lang: model.language))
    }

    @ViewBuilder
    private var footer: some View {
        if let critical = model.mostCritical {
            HStack(spacing: 8) {
                UsageRing(percent: critical.window.usedPercent)
                Text("\(critical.provider.displayName) \(critical.window.label)".isolated)
                    .font(model.typo.mono(11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(UsageText.percent(critical.window.usedPercent).ltrIsolated)
                    .font(model.typo.mono(11, .medium))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
            }
            .frame(height: 16)
        } else {
            Text(model.awakeStatus.line(model.language))
                .font(model.typo.sans(11))
                .foregroundStyle(Theme.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Medium

/// 440 × 176: headline with the usage ring · up to 3 session rows · `+N more` or the awake line.
struct DesktopMedium: View {
    let model: NotchModel
    let surface: NotchSurface

    var body: some View {
        let sessions = model.listSessions
        let cap = DesktopWidgetView.mediumRowCap
        VStack(spacing: 0) {
            DesktopHeadline(model: model, trailing: AnyView(UsageWing(model: model)))
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .frame(height: 40, alignment: .top)
            VStack(spacing: 0) {
                if sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.language.t(.noSessions))
                            .font(model.typo.sans(13))
                            .foregroundStyle(Theme.secondary)
                        Text(model.language.t(.noSessionsNote))
                            .font(model.typo.sans(12))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(sessions.prefix(cap).enumerated()), id: \.element.id) { index, session in
                        SessionRowView(session: session, cells: model.cells(session), model: model,
                                       hovered: surface.hoveredRow == index, compact: true)
                            .onTapGesture { NotchActions.focus(session, model: model, surface: surface) }
                            .modifier(RiseIn(index: index, model: model))
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: CGFloat(cap) * NotchLayout.rowHeight, alignment: .top)
            Group {
                if sessions.count > cap {
                    MoreLine(model: model, count: sessions.count - cap)
                        .padding(.horizontal, 8)
                } else {
                    Text(model.awakeStatus.line(model.language))
                        .font(model.typo.sans(12))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: NotchLayout.moreLineHeight)
            Spacer(minLength: 0)
        }
    }
}
