import CoreGraphics
import Foundation

/// What the notch needs to know about one screen, copied out of `NSScreen` so the math is testable.
struct ScreenInfo: Equatable, Sendable {
    var frame: CGRect
    var visibleFrame: CGRect
    /// `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`: nil on screens without a notch.
    var auxiliaryTopLeft: CGRect?
    var auxiliaryTopRight: CGRect?
    /// `NSScreen.safeAreaInsets.top`: 0 on screens without a notch.
    var safeAreaTop: CGFloat

    var hasNotch: Bool { NotchGeometry(screen: self) != nil }
}

/// Fixed sizes of the notch states (design.md §5). Everything is on the 4pt grid; the heights follow from the
/// layout, so the shape's path and the content agree without measuring.
enum NotchLayout {
    /// Concave flare radius where each side meets the top edge. Drawn outside the stated width.
    static let flare: CGFloat = 6
    /// Wing width on each side of the notch while anything is shown.
    static let wing: CGFloat = 68
    /// Peek, expanded and live activity width (at least).
    static let openMinWidth: CGFloat = 440
    static let rowHeight: CGFloat = 32
    static let moreLineHeight: CGFloat = 24
    static let labelHeight: CGFloat = 24
    static let weekCardHeight: CGFloat = 162
    static let awakeRowHeight: CGFloat = 44
    static let collapsedRadius: CGFloat = 10
    static let openRadius: CGFloat = 20

    static let collapsedRowCap = 3
    static let peekRowCap = 4
    static let expandedRowCap = 6
    static let panelRowCap = 5

    /// Window and shape sizes for the largest usage card: Claude and Codex with two windows each, Cursor with one.
    static let maxUsageBlocks = [2, 2, 1]

    static func collapsedWidth(notchWidth: CGFloat) -> CGFloat { notchWidth + 2 * wing }
    static func openWidth(notchWidth: CGFloat) -> CGFloat { max(collapsedWidth(notchWidth: notchWidth), openMinWidth) }

    /// Rows plus the `+N more` line (`notchH + 4 + rows × 32 + 12`, + 24 for the line).
    static func peekHeight(band: CGFloat, rows: Int, more: Bool) -> CGFloat {
        band + peekBody(rows: rows, more: more)
    }

    static func peekBody(rows: Int, more: Bool) -> CGFloat {
        4 + CGFloat(rows) * rowHeight + 12 + (more ? moreLineHeight : 0)
    }

    static func liveHeight(band: CGFloat) -> CGFloat { band + liveBody }
    static let liveBody: CGFloat = 4 + 36 + 12

    /// One block per enabled provider (`windows` rows each), hairlines between them. No blocks: the one
    /// `Usage off` row.
    static func usageCardHeight(blocks: [Int]) -> CGFloat {
        guard !blocks.isEmpty else { return 12 + 24 + 12 }
        return blocks.reduce(0) { $0 + usageBlockHeight(windows: $1) } + CGFloat(blocks.count - 1)
    }

    static func usageBlockHeight(windows: Int) -> CGFloat { 12 + 20 + 4 + CGFloat(max(windows, 1)) * 24 + 12 }

    /// Sessions label, rows (scrolling past 6), the week card, the usage card and the awake row.
    static func expandedBody(rows: Int, usageBlocks: [Int]) -> CGFloat {
        let visibleRows = CGFloat(min(max(rows, 1), expandedRowCap))
        return labelHeight + 4 + visibleRows * rowHeight
            + 8 + labelHeight + weekCardHeight
            + 8 + labelHeight + usageCardHeight(blocks: usageBlocks)
            + 16 + awakeRowHeight
    }

    static func expandedHeight(band: CGFloat, rows: Int, usageBlocks: [Int]) -> CGFloat {
        band + expandedBody(rows: rows, usageBlocks: usageBlocks)
    }

    static func maxExpandedBody() -> CGFloat { expandedBody(rows: expandedRowCap, usageBlocks: maxUsageBlocks) }

    /// Pill (screens without a notch, design.md §9).
    static let pillHeight: CGFloat = 28
    static let pillGap: CGFloat = 8
    static let pillBelowMenuBar: CGFloat = 6
    /// The pill can always be dragged this far down from the top of the screen, even on a screen too short for the
    /// Expanded panel under it.
    static let pillDragBand: CGFloat = 120

    /// Pill width: grid · 8 · divider · 8 · ring + figure (128 with usage), or the grid alone.
    static func pillWidth(gridWidth: CGFloat, usage: Bool) -> CGFloat {
        usage ? 12 + gridWidth + 8 + 1 + 8 + 14 + 4 + 23 + 12 : 12 + gridWidth + 12
    }

    static func evenCeil(_ value: CGFloat) -> CGFloat {
        let v = ceil(value)
        return v.truncatingRemainder(dividingBy: 2) == 0 ? v : v + 1
    }
}

/// Where the notch is on one screen and where the notch window goes. `nil` on screens without a notch.
struct NotchGeometry: Equatable, Sendable {
    /// Physical notch, from the auxiliary areas (`frame.width − left.width − right.width`).
    let notchWidth: CGFloat
    /// `safeAreaInsets.top`; the menu bar is the same height.
    let notchHeight: CGFloat
    let notchMidX: CGFloat
    /// Top edge of the screen (the shape is flush with it).
    let top: CGFloat

    init?(screen: ScreenInfo) {
        guard let left = screen.auxiliaryTopLeft, let right = screen.auxiliaryTopRight, screen.safeAreaTop > 0 else {
            return nil
        }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        notchWidth = width
        notchHeight = screen.safeAreaTop
        notchMidX = screen.frame.minX + left.width + width / 2
        top = screen.frame.maxY
    }

    var collapsedWidth: CGFloat { NotchLayout.collapsedWidth(notchWidth: notchWidth) }
    var openWidth: CGFloat { NotchLayout.openWidth(notchWidth: notchWidth) }

    /// Sized once to the largest state (Expanded); the window never resizes. Even width, integral origin.
    var windowFrame: CGRect {
        let width = NotchLayout.evenCeil(openWidth + 2 * NotchLayout.flare)
        let height = NotchLayout.evenCeil(notchHeight + NotchLayout.maxExpandedBody())
        return CGRect(x: floor(notchMidX - width / 2), y: top - height, width: width, height: height)
    }

    /// The notch's center inside the window (may be a half point: the shape, not the window, centers on it).
    var centerX: CGFloat { notchMidX - windowFrame.minX }

    /// The visible shape in screen coordinates, flares included, for a shape of `width` × `height`.
    func shapeRect(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: notchMidX - width / 2 - NotchLayout.flare, y: top - height,
               width: width + 2 * NotchLayout.flare, height: height)
    }
}

/// Where the pill goes on a screen without a notch (design.md §9): centered, 6pt below the menu bar, draggable down to
/// where the Expanded panel under it would leave the screen, remembered per display as an offset from the default spot.
struct PillGeometry: Equatable, Sendable {
    let screen: ScreenInfo
    /// The panel under the pill (peek, expanded, live activity) is this wide.
    let panelWidth: CGFloat = NotchLayout.openMinWidth

    var menuBarHeight: CGFloat {
        let h = screen.frame.maxY - screen.visibleFrame.maxY
        return h > 0 ? h : 24
    }

    /// Window: room for the panel and its shadow under the pill.
    var windowSize: CGSize {
        CGSize(width: NotchLayout.evenCeil(panelWidth + 48),
               height: NotchLayout.evenCeil(NotchLayout.pillHeight + NotchLayout.pillGap + NotchLayout.maxExpandedBody() + 32))
    }

    /// Top of the pill with no offset.
    var defaultTop: CGFloat { screen.frame.maxY - menuBarHeight - NotchLayout.pillBelowMenuBar }

    /// Keeps the pill's center on screen and the pill under the menu bar, high enough that the Expanded panel opening
    /// under it stays above the Dock (on a short screen, at least the top 120pt).
    func clamp(_ offset: CGSize, pillWidth: CGFloat) -> CGSize {
        let half = pillWidth / 2
        let minX = screen.frame.minX + half - screen.frame.midX
        let maxX = screen.frame.maxX - half - screen.frame.midX
        let highest = screen.frame.maxY - menuBarHeight
        let band = screen.frame.maxY - NotchLayout.pillDragBand + NotchLayout.pillHeight
        let fits = screen.visibleFrame.minY + NotchLayout.pillHeight + NotchLayout.pillGap + NotchLayout.maxExpandedBody()
        let lowest = min(band, fits)
        let top = min(max(defaultTop + offset.height, lowest), highest)
        return CGSize(width: min(max(offset.width, minX), maxX), height: top - defaultTop)
    }

    /// Window frame for an offset: the pill sits at the window's top center.
    func windowFrame(offset: CGSize) -> CGRect {
        let size = windowSize
        let midX = screen.frame.midX + offset.width
        let top = defaultTop + offset.height
        return CGRect(x: floor(midX - size.width / 2), y: floor(top - size.height), width: size.width, height: size.height)
    }
}

/// Where the desktop widget goes on one screen (Phase 6). Positions are offsets of the widget's top-left from the
/// screen's top-left corner (x right, y down), so they survive a change of resolution and arrangement.
struct DesktopWidgetGeometry: Equatable, Sendable {
    let screen: ScreenInfo

    /// Default distance from the visible frame's top-right corner.
    static let inset: CGFloat = 24
    /// Dragging snaps to this grid.
    static let snap: CGFloat = 8
    static let smallSide: CGFloat = 176
    static let mediumHeight: CGFloat = 176

    /// Small is square; Medium and Large are the notch's open width. Large grows with the sessions like Expanded.
    static func size(_ size: DesktopWidgetSize, rows: Int, usageBlocks: [Int]) -> CGSize {
        switch size {
        case .small: CGSize(width: smallSide, height: smallSide)
        case .medium: CGSize(width: NotchLayout.openMinWidth, height: mediumHeight)
        case .large: CGSize(width: NotchLayout.openMinWidth, height: NotchLayout.expandedBody(rows: rows, usageBlocks: usageBlocks))
        }
    }

    /// Top right of the visible frame, `inset` in from both edges.
    func defaultOffset(size: CGSize) -> CGPoint {
        let visible = screen.visibleFrame
        return CGPoint(x: visible.maxX - Self.inset - size.width - screen.frame.minX,
                       y: screen.frame.maxY - (visible.maxY - Self.inset))
    }

    /// Keeps the whole widget inside the visible frame (under the menu bar, above the Dock). A widget taller than the
    /// visible frame keeps its top edge on screen.
    func clamp(_ offset: CGPoint, size: CGSize) -> CGPoint {
        let visible = screen.visibleFrame
        let minX = visible.minX - screen.frame.minX
        let maxX = max(minX, visible.maxX - size.width - screen.frame.minX)
        let minY = screen.frame.maxY - visible.maxY
        let maxY = max(minY, screen.frame.maxY - visible.minY - size.height)
        return CGPoint(x: min(max(offset.x, minX), maxX), y: min(max(offset.y, minY), maxY))
    }

    /// The nearest point on the snap grid, then clamped (an edge wins over the grid).
    func snapped(_ offset: CGPoint, size: CGSize) -> CGPoint {
        clamp(CGPoint(x: (offset.x / Self.snap).rounded() * Self.snap, y: (offset.y / Self.snap).rounded() * Self.snap), size: size)
    }

    /// Window frame (AppKit coordinates, integral) for an offset.
    func frame(offset: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: floor(screen.frame.minX + offset.x), y: floor(screen.frame.maxY - offset.y - size.height),
               width: size.width, height: size.height)
    }

    /// The offset of a window frame on this screen (the inverse of `frame`).
    func offset(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX - screen.frame.minX, y: screen.frame.maxY - frame.maxY)
    }
}
