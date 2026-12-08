import SwiftUI

// MARK: - Root (notch)

/// Everything drawn in the notch window: the black shape and the content clipped to it. The window is the size of
/// the largest state; only the path and the content inside it animate (design.md §5, §7).
struct NotchRootView: View {
    let model: NotchModel
    let surface: NotchSurface
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    /// The notch's center in the window.
    let centerX: CGFloat

    private var collapsedWidth: CGFloat { NotchLayout.collapsedWidth(notchWidth: notchWidth) }
    private var openWidth: CGFloat { NotchLayout.openWidth(notchWidth: notchWidth) }

    var body: some View {
        let dims = NotchRootView.dims(model: model, surface: surface, notchWidth: notchWidth, notchHeight: notchHeight)
        let shape = NotchShape(width: dims.width, height: dims.height, bottomRadius: dims.radius, centerX: centerX)
        ZStack(alignment: .topLeading) {
            shape.fill(Theme.notch)
            // Positioned in window coordinates (left to right); only the content inside follows the language.
            VStack(spacing: 0) {
                CollapsedBand(model: model, width: collapsedWidth, height: notchHeight, notchWidth: notchWidth)
                    .opacity(surface.shown ? 1 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { NotchActions.tapBand(surface) }
                NotchBody(model: model, surface: surface, notchHeight: notchHeight)
            }
            .frame(width: openWidth, alignment: .top)
            .environment(\.layoutDirection, model.language.layoutDirection)
            .padding(.leading, centerX - openWidth / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(shape)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .preferredColorScheme(.dark)
    }

    /// Shape size per state (design.md §5).
    static func dims(model: NotchModel, surface: NotchSurface, notchWidth: CGFloat, notchHeight: CGFloat)
        -> (width: CGFloat, height: CGFloat, radius: CGFloat) {
        let open = NotchLayout.openWidth(notchWidth: notchWidth)
        guard surface.shown else { return (notchWidth, notchHeight, NotchLayout.collapsedRadius) }
        switch surface.mode {
        case .peek:
            let rows = model.notchSessions.count
            return (open, NotchLayout.peekHeight(band: notchHeight, rows: min(rows, NotchLayout.peekRowCap),
                                                 more: rows > NotchLayout.peekRowCap), NotchLayout.openRadius)
        case .expanded:
            return (open, NotchLayout.expandedHeight(band: notchHeight, rows: model.listSessions.count,
                                                     usageBlocks: model.usageBlocks), NotchLayout.openRadius)
        case .collapsed:
            if model.live != nil { return (open, NotchLayout.liveHeight(band: notchHeight), NotchLayout.openRadius) }
            return (NotchLayout.collapsedWidth(notchWidth: notchWidth), notchHeight, NotchLayout.collapsedRadius)
        }
    }
}

/// Taps shared by the notch and the pill.
@MainActor
enum NotchActions {
    /// A click on the band opens Expanded; a second click on the band closes it.
    static func tapBand(_ surface: NotchSurface) {
        guard surface.shown else { return }
        withAnimation(Motion.ease(surface.mode == .expanded ? Motion.close : Motion.expand)) {
            surface.mode = surface.mode == .expanded ? .collapsed : .expanded
        }
    }

    static func expand(_ surface: NotchSurface) {
        withAnimation(Motion.ease(Motion.expand)) { surface.mode = .expanded }
    }

    static func focus(_ session: AgentSession, model: NotchModel, surface: NotchSurface) {
        model.onFocus(session)
        withAnimation(Motion.ease(Motion.close)) { surface.mode = .collapsed }
    }
}

/// What grows under the band: peek rows, Expanded, or the live activity.
struct NotchBody: View {
    let model: NotchModel
    let surface: NotchSurface
    let notchHeight: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            if surface.shown {
                switch surface.mode {
                case .peek:
                    PeekList(model: model, surface: surface).transition(.notchContent(model))
                case .expanded:
                    ExpandedView(model: model, surface: surface).transition(.notchContent(model))
                case .collapsed:
                    if let live = model.live {
                        LiveActivityView(model: model, activity: live)
                            .contentShape(Rectangle())
                            .onTapGesture { NotchActions.expand(surface) }
                            .transition(.notchContent(model))
                            .id(live.at)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

extension AnyTransition {
    /// Content inside a growing shape: fades in and rises 6pt, 160 ms, 80 ms after the path. Leaves at once.
    @MainActor
    static func notchContent(_ model: NotchModel) -> AnyTransition {
        if model.isStatic { return .identity }
        let rise: AnyTransition = model.reduceMotion ? .opacity : .opacity.combined(with: .offset(y: Motion.rise))
        return .asymmetric(insertion: rise.animation(Motion.ease(Motion.feedback).delay(model.reduceMotion ? 0 : Motion.contentDelay)),
                           removal: .opacity.animation(Motion.ease(0.1)))
    }
}

/// Rows staggered 40 ms apart as they appear (max 6).
struct RiseIn: ViewModifier {
    let index: Int
    let model: NotchModel
    @State private var shown = false

    func body(content: Content) -> some View {
        let visible = shown || model.isStatic
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || model.reduceMotion ? 0 : Motion.rise)
            .onAppear {
                guard !shown else { return }
                let delay = model.reduceMotion ? 0 : Motion.contentDelay + Motion.rowStagger * Double(min(index, 6))
                withAnimation(Motion.ease(Motion.feedback).delay(delay)) { shown = true }
            }
    }
}

// MARK: - Collapsed band

/// The band (`notchH` tall): the grid in the leading wing, the usage ring in the trailing wing, the hardware notch in
/// between. The same in every state, so nothing jumps when the shape grows.
struct CollapsedBand: View {
    let model: NotchModel
    let width: CGFloat
    let height: CGFloat
    let notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            AgentsWing(model: model)
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .frame(width: NotchLayout.wing, height: height, alignment: .trailing)
            Color.clear.frame(width: max(0, width - 2 * NotchLayout.wing), height: height)
            UsageWing(model: model)
                .padding(.leading, 8)
                .padding(.trailing, 12)
                .frame(width: NotchLayout.wing, height: height, alignment: .trailing)
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        NotchAccessibility.summary(sessions: NotchRows.visible(model.notchSessions, now: model.now), cells: model.cells,
                                   now: model.now, usage: model.mostCritical, lang: model.language)
    }
}

/// The collapsed grid: up to 3 rows × 6 minutes, or 4 minutes and `+N` with overflow.
struct AgentsWing: View {
    let model: NotchModel

    var body: some View {
        let layout = model.collapsed
        HStack(spacing: 4) {
            if layout.hidden > 0 {
                Text("+\(layout.hidden)".ltrIsolated)
                    .font(model.typo.mono(11))
                    .foregroundStyle(layout.hiddenNeedsYou ? Theme.accent : Theme.secondary)
                    .fixedSize()
            }
            CollapsedGrid(model: model, layout: layout)
        }
    }
}

struct CollapsedGrid: View {
    let model: NotchModel
    let layout: NotchRows.Collapsed

    var body: some View {
        let rows = layout.rows.map { session in
            GridRow(id: session.id, cells: model.cells(session).suffix(layout.columns).map { $0 },
                    dimmed: session.state == .done)
        }
        ActivityGrid(rows: rows, columns: layout.columns, minute: model.minute, animated: model.cellAnimations,
                     increasedContrast: model.increaseContrast)
            .frame(width: GridMetrics.minute.width(columns: layout.columns), height: GridMetrics.minute.height(rows: 3))
    }
}

/// The most critical usage window: a 14pt ring and its figure. Empty when usage is off or unknown.
struct UsageWing: View {
    let model: NotchModel

    var body: some View {
        if let critical = model.mostCritical {
            HStack(spacing: 4) {
                UsageRing(percent: critical.window.usedPercent)
                Text(UsageText.percent(critical.window.usedPercent).ltrIsolated)
                    .font(model.typo.mono(11))
                    .foregroundStyle(Theme.secondary)
                    .contentTransition(.opacity)
                    .animation(model.animationsEnabled ? Motion.ease(Motion.feedback) : nil, value: Int(critical.window.usedPercent))
                    .fixedSize()
            }
        }
    }
}

/// 14 × 14, 2pt stroke on the track, starting at 12 o'clock (counter-clockwise in right-to-left). Never animates on
/// load and never spins; a new value moves the arc on the standard curve.
struct UsageRing: View {
    let percent: Double
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 2)
            Circle()
                .trim(from: 0, to: min(max(percent, 0), 100) / 100)
                .stroke(Theme.usage(percent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.ease(Motion.cellShift), value: percent)
        }
        .padding(1)
        .frame(width: size, height: size)
        .flipsForRightToLeftLayoutDirection(true)
    }
}

// MARK: - Session row

/// One session (design.md §5 row columns): strip · 12 · title · 8 · tool · state word · 8 · duration.
struct SessionRowView: View {
    let session: AgentSession
    let cells: [ActivityTimeline.Cell]
    let model: NotchModel
    var columns = ActivityTimeline.stripMinutes
    var hovered = false
    /// Menu bar panel: the tool is the first thing dropped when the title needs the room.
    var compact = false

    private var lang: Language { model.language }
    private var typo: Typo { model.typo }

    var body: some View {
        HStack(spacing: 0) {
            ActivityGrid(rows: [GridRow(id: session.id, cells: cells.suffix(columns).map { $0 })], columns: columns,
                         minute: model.minute, animated: model.cellAnimations, increasedContrast: model.increaseContrast)
                .frame(width: GridMetrics.minute.width(columns: columns), height: GridMetrics.minute.cell)
                .accessibilityElement()
                .accessibilityLabel(lang.f(.a11yStrip, NotchAccessibility.activityWord(cells, lang: lang)))
            Color.clear.frame(width: 12, height: 1)
            if compact {
                ViewThatFits(in: .horizontal) {
                    middle(tool: true)
                    middle(tool: false)
                }
            } else {
                middle(tool: true)
            }
            Color.clear.frame(width: 8, height: 1)
            Text(DurationFormat.row(session, now: model.now, lang: lang))
                .font(typo.figure(11))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: NotchLayout.rowHeight)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovered ? Theme.raised : .clear))
        .animation(model.animationsEnabled ? Motion.ease(Motion.feedback) : nil, value: hovered)
        .contentShape(Rectangle())
    }

    private func middle(tool: Bool) -> some View {
        HStack(spacing: 0) {
            Text(session.displayTitle.isolated)
                .font(typo.sans(13))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: compact ? nil : 128, alignment: .leading)
                .fixedSize(horizontal: tool || !compact, vertical: false)
            if tool {
                Color.clear.frame(width: 8, height: 1)
                Text(session.tool.isolated)
                    .font(typo.mono(11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: compact, vertical: false)
            }
            Spacer(minLength: 8)
            Text(lang.t(session.state.wordKey))
                .font(typo.sans(12))
                .foregroundStyle(stateColor)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var stateColor: Color {
        switch session.state {
        case .needsYou: Theme.accent
        case .failed, .stuck: Theme.danger
        default: Theme.secondary
        }
    }
}

// MARK: - Peek

struct PeekList: View {
    let model: NotchModel
    let surface: NotchSurface

    var body: some View {
        let sessions = model.notchSessions
        VStack(spacing: 0) {
            ForEach(Array(sessions.prefix(NotchLayout.peekRowCap).enumerated()), id: \.element.id) { index, session in
                SessionRowView(session: session, cells: model.cells(session), model: model,
                               hovered: surface.hoveredRow == index)
                    .onTapGesture { NotchActions.focus(session, model: model, surface: surface) }
                    .modifier(RiseIn(index: index, model: model))
            }
            if sessions.count > NotchLayout.peekRowCap {
                MoreLine(model: model, count: sessions.count - NotchLayout.peekRowCap)
                    .onTapGesture { NotchActions.expand(surface) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }
}

struct MoreLine: View {
    let model: NotchModel
    let count: Int

    var body: some View {
        Text(model.language.f(.moreCount, count))
            .font(model.typo.sans(12))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: NotchLayout.moreLineHeight, maxHeight: NotchLayout.moreLineHeight, alignment: .leading)
            .contentShape(Rectangle())
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    let model: NotchModel
    let surface: NotchSurface

    private var lang: Language { model.language }
    private var typo: Typo { model.typo }

    var body: some View {
        let sessions = model.listSessions
        VStack(spacing: 0) {
            NotchLabel(text: lang.t(.sessionsSection), model: model)
            rows(sessions)
                .padding(.horizontal, 8)
                .padding(.top, 4)
            Color.clear.frame(height: 8)
            NotchLabel(text: lang.t(.last7Days), model: model,
                       trailing: lang.f(.agentTime, DurationFormat.hours(minutes: model.timeline.weekTotal(now: model.now), lang: lang)))
            WeekCard(model: model, hovered: surface.hoveredHour)
                .padding(.horizontal, 16)
            Color.clear.frame(height: 8)
            NotchLabel(text: lang.t(.usageSection), model: model)
            UsageCard(usage: model.usage, typo: typo, now: model.now, onTurnOn: model.onOpenSettings)
                .padding(.horizontal, 16)
            Color.clear.frame(height: 16)
            AwakeRow(model: model)
        }
    }

    @ViewBuilder
    private func rows(_ sessions: [AgentSession]) -> some View {
        let list = VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                SessionRowView(session: session, cells: model.cells(session), model: model,
                               hovered: surface.hoveredRow == index)
                    .onTapGesture { NotchActions.focus(session, model: model, surface: surface) }
                    .modifier(RiseIn(index: index, model: model))
            }
        }
        if sessions.count > NotchLayout.expandedRowCap {
            ScrollView(.vertical, showsIndicators: false) { list }
                .frame(height: CGFloat(NotchLayout.expandedRowCap) * NotchLayout.rowHeight)
        } else if sessions.isEmpty {
            Text(lang.t(.noSessions))
                .font(typo.sans(12))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: NotchLayout.rowHeight, maxHeight: NotchLayout.rowHeight, alignment: .leading)
        } else {
            list
        }
    }
}

/// Section label (`Sessions`, `Last 7 days`, `Usage`): 24 tall, text on the bottom with 4 below, 16 from the edge.
struct NotchLabel: View {
    let text: String
    let model: NotchModel
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(text)
                .font(model.typo.sans(11, .medium))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(model.typo.figure(11))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .frame(height: NotchLayout.labelHeight, alignment: .bottom)
    }
}

// MARK: - Week card

/// `Last 7 days`: 7 day rows × 24 hour cells (10pt, gap 4), today ending at the current hour, a footer with the
/// lid-closed line and the `0m`–`90m+` legend; hovering a cell puts that hour in the footer.
struct WeekCard: View {
    let model: NotchModel
    let hovered: NotchSurface.WeekHover?

    private var lang: Language { model.language }
    private var typo: Typo { model.typo }

    var body: some View {
        let week = model.timeline.week(now: model.now)
        let hour = Calendar.current.component(.hour, from: model.now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 44, height: 16)
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? "\(h)" : "")
                        .font(typo.mono(11))
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                        .frame(width: h == 23 ? 10 : 14, height: 16, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            Color.clear.frame(height: 4)
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                        Text(index == week.count - 1 ? lang.t(.today) : Self.weekday(day.date, lang: lang))
                            .font(typo.sans(11))
                            .foregroundStyle(index == week.count - 1 ? Theme.secondary : Theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: 40, height: 10, alignment: .leading)
                    }
                }
                ActivityGrid(rows: rows(week, currentHour: hour), columns: 24, metrics: .week, minute: model.minute,
                             animated: model.cellAnimations, increasedContrast: model.increaseContrast)
                    .frame(width: GridMetrics.week.width(columns: 24), height: GridMetrics.week.height(rows: 7))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(week.map { Self.spoken($0, lang: lang) }.joined(separator: ". "))
                Spacer(minLength: 0)
            }
            Color.clear.frame(height: 8)
            HStack(spacing: 8) {
                Text(footer(week))
                    .font(typo.sans(12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                legend
            }
            .frame(height: 16)
        }
        .padding(12)
        .frame(height: NotchLayout.weekCardHeight, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    private func rows(_ week: [ActivityTimeline.WeekDay], currentHour: Int) -> [GridRow] {
        week.enumerated().map { index, day in
            let isToday = index == week.count - 1
            return GridRow(id: "day\(index)", cells: (0..<24).map { h in
                isToday && h > currentHour ? nil : .ink(ActivityTimeline.weekStep(minutes: day.day.hours[h]))
            })
        }
    }

    private func footer(_ week: [ActivityTimeline.WeekDay]) -> String {
        if let hovered, hovered.day < week.count {
            let day = week[hovered.day]
            let start = Calendar.current.date(bySettingHour: hovered.hour, minute: 0, second: 0, of: day.date) ?? day.date
            let end = start.addingTimeInterval(3600)
            let name = hovered.day == week.count - 1 ? lang.t(.today) : Self.weekday(day.date, lang: lang)
            let span = "\(UsageText.time(start, lang: lang))–\(UsageText.time(end, lang: lang))"
            return "\(name) \(span.ltrIsolated) · " + lang.f(.agentTime, DurationFormat.hours(minutes: day.day.hours[hovered.hour], lang: lang))
        }
        if week.allSatisfy({ $0.day.total == 0 }) { return lang.t(.noAgentTime) }
        guard model.timeline.lidClosedKnown else { return "" }
        return lang.f(.awakeLidClosed, DurationFormat.hours(minutes: model.timeline.weekLidClosed(now: model.now), lang: lang))
    }

    private var legend: some View {
        HStack(spacing: 4) {
            Text(lang.t(.legendMin)).font(typo.figure(11)).foregroundStyle(Theme.muted).padding(.trailing, 4)
            ForEach(0..<5, id: \.self) { step in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Theme.cell[step])
                    .frame(width: 10, height: 10)
            }
            Text(lang.t(.legendMax)).font(typo.figure(11)).foregroundStyle(Theme.muted).padding(.leading, 4)
        }
        .fixedSize()
    }

    static func weekday(_ date: Date, lang: Language) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter.string(from: date)
    }

    /// `Tuesday, 9 hours 40 minutes of agent time, busiest at 14:00`.
    static func spoken(_ day: ActivityTimeline.WeekDay, lang: Language) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        let name = formatter.string(from: day.date)
        guard day.day.total > 0, let busiest = day.day.hours.indices.max(by: { day.day.hours[$0] < day.day.hours[$1] }) else {
            return lang.f(.a11yDayNone, name)
        }
        let at = Calendar.current.date(bySettingHour: busiest, minute: 0, second: 0, of: day.date) ?? day.date
        return lang.f(.a11yDay, name, NotchAccessibility.spoken(TimeInterval(day.day.total * 60), lang: lang),
                      UsageText.time(at, lang: lang))
    }
}

// MARK: - Usage card

/// One block per enabled provider: name and plan, then one row per window (label · bar · percent · countdown).
/// Shared by Expanded (its own card) and the menu bar panel (inside the panel's card).
struct UsageCard: View {
    let usage: UsageService?
    let typo: Typo
    let now: Date
    let onTurnOn: () -> Void
    var inset: CGFloat = 12
    var chrome = true

    private var lang: Language { typo.lang }

    var body: some View {
        let shown = usage?.shownProviders ?? []
        VStack(spacing: 0) {
            if shown.isEmpty {
                HStack {
                    Text(lang.t(.usageOff)).font(typo.sans(12)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Button(lang.t(.usageTurnOn), action: onTurnOn)
                        .buttonStyle(.plain)
                        .font(typo.sans(12, .medium))
                        .foregroundStyle(Theme.secondary)
                        .underline()
                }
                .frame(height: 24)
                .padding(12)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element) { index, provider in
                    if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                    block(provider, usage?.snapshots[provider])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chrome ? Theme.card : .clear))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(chrome ? Theme.stroke : .clear, lineWidth: 1))
    }

    private func block(_ provider: UsageProviderID, _ snapshot: UsageSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(provider.displayName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                if let plan = snapshot?.plan { Text(plan.isolated).font(typo.mono(11)).foregroundStyle(Theme.muted) }
                Spacer(minLength: 4)
                if let snapshot, !snapshot.windows.isEmpty, let fetched = snapshot.fetchedAt, now.timeIntervalSince(fetched) >= 5 * 60 {
                    Text(lang.f(.usageUpdated, DurationFormat.short(now.timeIntervalSince(fetched), lang: lang)))
                        .font(typo.figure(11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .frame(height: 20)
            Color.clear.frame(height: 4)
            if let snapshot, !snapshot.windows.isEmpty {
                ForEach(Array(snapshot.windows.enumerated()), id: \.offset) { _, window in
                    UsageWindowRow(typo: typo, label: window.label, percent: window.usedPercent,
                                   countdown: window.spend?.text.ltrIsolated ?? UsageText.countdown(window.resetsAt, now: now, lang: lang))
                }
            } else if let fetched = snapshot?.fetchedAt {
                UsageWindowRow(typo: typo, label: "", percent: nil, countdown: lang.f(.usageNoDataSince, UsageText.day(fetched, lang: lang)))
            } else {
                UsageWindowRow(typo: typo, label: "", percent: nil, countdown: lang.t(.usageNotAvailable))
            }
        }
        .padding(.vertical, chrome ? 12 : 4)
        .padding(.horizontal, inset)
    }
}

/// `label 28 · bar (flex, 4 tall) · percent 40 · countdown 132`, 8 apart.
struct UsageWindowRow: View {
    let typo: Typo
    let label: String
    let percent: Double?
    let countdown: String

    var body: some View {
        HStack(spacing: 8) {
            Text(label.isolated).font(typo.mono(11)).foregroundStyle(Theme.muted).frame(width: 28, alignment: .leading)
            UsageBar(percent: percent ?? 0)
            Text(UsageText.percent(percent).ltrIsolated)
                .font(typo.mono(12, .medium))
                .foregroundStyle(Theme.text)
                .frame(width: 40, alignment: .trailing)
            Text(countdown)
                .font(typo.figure(11))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: chromeCountdownWidth, alignment: .trailing)
        }
        .frame(height: 24)
    }

    private var chromeCountdownWidth: CGFloat { 132 }
}

/// 4 tall, radius 2: track, then the fill (amber at 80%, danger at 95%). Fills from the leading edge.
struct UsageBar: View {
    let percent: Double
    var width: CGFloat? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.track)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.usage(percent))
                    .frame(width: geo.size.width * min(max(percent, 0), 100) / 100)
            }
        }
        .frame(width: width, height: 4)
        .frame(maxWidth: width == nil ? .infinity : nil)
    }
}

// MARK: - Awake row

struct AwakeRow: View {
    let model: NotchModel

    var body: some View {
        let status = model.awakeStatus
        HStack(spacing: 8) {
            AwakeCell(cell: status.cell, size: 8)
            Text(status.line(model.language))
                .font(model.typo.sans(12))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button(model.language.t(.settingsButton)) { model.onOpenSettings() }
                .buttonStyle(NotchGhostButton(typo: model.typo))
        }
        .padding(.horizontal, 16)
        .frame(height: NotchLayout.awakeRowHeight)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

/// The awake and hero cell: a flat rounded square (radius 25% of its side) that shows the state.
struct AwakeCell: View {
    let cell: AwakeStatus.Cell
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 4, style: .continuous)
        Group {
            switch cell {
            case .awake: shape.fill(Theme.text)
            case .needsYou: shape.fill(Theme.accent)
            case .battery: shape.fill(Theme.danger)
            case .idle: shape.strokeBorder(Theme.muted, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
    }
}

/// `Settings`: 24 tall, 10 side padding, radius 8, hairline.
struct NotchGhostButton: ButtonStyle {
    let typo: Typo

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(typo.sans(12, .medium))
            .foregroundStyle(configuration.isPressed ? Theme.muted : Theme.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

// MARK: - Live activity

/// One row: 16 inset, the 94pt leading slot (the session's strip, or a usage bar), title and detail, tool at the end.
struct LiveActivityView: View {
    let model: NotchModel
    let activity: LiveActivity

    var body: some View {
        let lines = activity.lines(model.language, now: model.now)
        HStack(spacing: 0) {
            Group {
                if let usage = activity.usage {
                    UsageBar(percent: usage.window.usedPercent, width: 94)
                } else if let session = activity.sessions.first {
                    ActivityGrid(rows: [GridRow(id: session.id, cells: model.cells(session).map { $0 })], columns: 12,
                                 minute: model.minute, animated: model.cellAnimations, increasedContrast: model.increaseContrast)
                        .frame(width: GridMetrics.minute.width(columns: 12), height: GridMetrics.minute.cell)
                }
            }
            .frame(width: 94, alignment: .leading)
            Color.clear.frame(width: 12, height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(lines.title.isolated)
                    .font(model.typo.sans(13, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(lines.detail)
                    .font(model.typo.sans(12))
                    .foregroundStyle(activity.kind == .needsYou ? Theme.accent : Theme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if activity.usage == nil, activity.sessions.count == 1, let tool = activity.sessions.first?.tool {
                Text(tool.isolated).font(model.typo.mono(11)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }
}

// MARK: - Pill (screens without a notch)

/// The pill window: the pill at the top center, and the peek / expanded / live panel 8pt below it.
struct PillRootView: View {
    let model: NotchModel
    let surface: NotchSurface

    var body: some View {
        VStack(spacing: NotchLayout.pillGap) {
            PillView(model: model)
                .opacity(surface.shown ? 1 : 0)
            ZStack(alignment: .top) {
                if surface.shown && (surface.mode != .collapsed || model.live != nil) {
                    let height = panelHeight
                    NotchBody(model: model, surface: surface, notchHeight: 0)
                        .frame(width: NotchLayout.openMinWidth, height: height, alignment: .top)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.notch))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color(hex: 0xEEF0F5).opacity(model.increaseContrast ? 0.2 : 0.1), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
                        .transition(.notchContent(model))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.layoutDirection, model.language.layoutDirection)
        .preferredColorScheme(.dark)
    }

    private var panelHeight: CGFloat {
        switch surface.mode {
        case .peek:
            let rows = model.notchSessions.count
            return NotchLayout.peekBody(rows: min(rows, NotchLayout.peekRowCap), more: rows > NotchLayout.peekRowCap)
        case .expanded:
            return NotchLayout.expandedBody(rows: model.listSessions.count, usageBlocks: model.usageBlocks)
        case .collapsed:
            return NotchLayout.liveBody
        }
    }
}

/// 28 tall, radius 14, 12 side padding: grid · 8 · divider · 8 · ring + figure.
struct PillView: View {
    let model: NotchModel

    var body: some View {
        HStack(spacing: 0) {
            AgentsWing(model: model)
            if model.mostCritical != nil {
                Color.clear.frame(width: 8, height: 1)
                Rectangle().fill(Theme.stroke).frame(width: 1, height: 12)
                Color.clear.frame(width: 8, height: 1)
                UsageWing(model: model)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: NotchLayout.pillHeight)
        .background(Capsule().fill(Theme.notch))
        .overlay(Capsule().stroke(Color(hex: 0xEEF0F5).opacity(model.increaseContrast ? 0.2 : 0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NotchAccessibility.summary(sessions: NotchRows.visible(model.notchSessions, now: model.now),
                                                       cells: model.cells, now: model.now, usage: model.mostCritical,
                                                       lang: model.language))
    }
}
