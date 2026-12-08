import AppKit
import SwiftUI

/// One row of cells, oldest first. `nil` cells are not drawn (today's hours after now in the week card).
struct GridRow: Equatable {
    var id: String
    var cells: [ActivityTimeline.Cell?]
    /// A done row in the collapsed grid: 40% at once, then it fades out when it leaves.
    var dimmed = false
}

/// Cell size, gap and corner radius (design.md §6 sizes).
struct GridMetrics: Equatable {
    var cell: CGFloat
    var gap: CGFloat
    var radius: CGFloat

    static let minute = GridMetrics(cell: 6, gap: 2, radius: 1.5)
    static let week = GridMetrics(cell: 10, gap: 4, radius: 2.5)

    var pitch: CGFloat { cell + gap }
    func width(columns: Int) -> CGFloat { CGFloat(columns) * pitch - gap }
    func height(rows: Int) -> CGFloat { rows > 0 ? CGFloat(rows) * pitch - gap : 0 }
}

/// The activity grid: plain `CALayer` cells in one view (design.md §7 CPU budget). A change is an implicit
/// `backgroundColor` tween on one layer, run by the render server; SwiftUI never re-lays out on a tick. Cells never
/// move. Rows re-center with a 4pt transform when rows join or leave, new rows fade in, leaving rows fade out.
/// The newest cell sits at the trailing end (the left in right-to-left layouts).
struct ActivityGrid: NSViewRepresentable {
    var rows: [GridRow]
    var columns: Int
    var metrics: GridMetrics = .minute
    /// Wall-clock minute the cells were read at: a new minute crossfades (240 ms), an event steps (160 ms).
    var minute: Int
    var animated: Bool
    var increasedContrast = false

    func makeNSView(context: Context) -> GridLayerView { GridLayerView() }

    func updateNSView(_ view: GridLayerView, context: Context) {
        view.update(rows: rows, columns: columns, metrics: metrics, minute: minute, animated: animated,
                    rtl: context.environment.layoutDirection == .rightToLeft, contrast: increasedContrast)
    }
}

final class GridLayerView: NSView {
    private var rowLayers: [String: CALayer] = [:]
    private var order: [String] = []
    private var state: (rows: [GridRow], columns: Int, metrics: GridMetrics, rtl: Bool, contrast: Bool)?
    private var lastMinute: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Layer-hosting: the cells are ours, AppKit doesn't manage them.
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = false
        layer = root
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard let state else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(rows: state.rows, metrics: state.metrics)
        CATransaction.commit()
    }

    func update(rows: [GridRow], columns: Int, metrics: GridMetrics, minute: Int, animated: Bool, rtl: Bool, contrast: Bool) {
        let shift = lastMinute.map { $0 != minute } ?? false
        lastMinute = minute
        let hadRows = !order.isEmpty
        state = (rows, columns, metrics, rtl, contrast)

        // Leaving rows fade out (240 ms), then go.
        let ids = Set(rows.map(\.id))
        for id in order where !ids.contains(id) {
            guard let layer = rowLayers.removeValue(forKey: id) else { continue }
            if animated {
                CATransaction.begin()
                CATransaction.setAnimationDuration(Motion.close)
                CATransaction.setAnimationTimingFunction(Motion.timing)
                CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
                layer.opacity = 0
                CATransaction.commit()
            } else {
                layer.removeFromSuperlayer()
            }
        }
        order = rows.map(\.id)

        // New rows: added in place, invisible if they should fade in.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var fresh: Set<String> = []
        for row in rows where rowLayers[row.id] == nil {
            let container = CALayer()
            container.opacity = animated && hadRows ? 0 : (row.dimmed ? 0.4 : 1)
            layer?.addSublayer(container)
            rowLayers[row.id] = container
            fresh.insert(row.id)
        }
        // Cell count, positions within the row, hidden cells, and the "dim at once" rule.
        for row in rows {
            guard let container = rowLayers[row.id] else { continue }
            syncCells(container, count: columns, metrics: metrics, rtl: rtl)
            if row.dimmed { container.opacity = 0.4 }
            for (i, cell) in (container.sublayers ?? []).enumerated() {
                cell.isHidden = (i < row.cells.count ? row.cells[i] : nil) == nil
            }
            if fresh.contains(row.id) {
                container.frame = frameFor(index: rows.firstIndex(of: row) ?? 0, count: rows.count, metrics: metrics)
                for (i, cell) in (container.sublayers ?? []).enumerated() {
                    if let c = i < row.cells.count ? row.cells[i] : nil { cell.backgroundColor = CellColors.color(c, increasedContrast: contrast) }
                }
            }
        }
        CATransaction.commit()

        // Geometry and fades: 240 ms re-center, 160 ms fade in.
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(Motion.cellShift)
            CATransaction.setAnimationTimingFunction(Motion.timing)
        } else {
            CATransaction.setDisableActions(true)
        }
        place(rows: rows, metrics: metrics)
        for row in rows where fresh.contains(row.id) && animated && hadRows {
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.cellStep)
            rowLayers[row.id]?.opacity = row.dimmed ? 0.4 : 1
            CATransaction.commit()
        }
        CATransaction.commit()

        // Colors: a new minute crossfades every cell at once (240 ms), an event steps one cell (160 ms).
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(shift ? Motion.cellShift : Motion.cellStep)
            CATransaction.setAnimationTimingFunction(Motion.timing)
        } else {
            CATransaction.setDisableActions(true)
        }
        for row in rows where !fresh.contains(row.id) {
            guard let cells = rowLayers[row.id]?.sublayers else { continue }
            for (i, cell) in cells.enumerated() {
                guard let c = i < row.cells.count ? row.cells[i] : nil else { continue }
                let color = CellColors.color(c, increasedContrast: contrast)
                if cell.backgroundColor != color { cell.backgroundColor = color }
            }
        }
        CATransaction.commit()
    }

    private func syncCells(_ container: CALayer, count: Int, metrics: GridMetrics, rtl: Bool) {
        var cells = container.sublayers ?? []
        while cells.count < count {
            let cell = CALayer()
            container.addSublayer(cell)
            cells.append(cell)
        }
        while cells.count > count { cells.removeLast().removeFromSuperlayer() }
        for (i, cell) in cells.enumerated() {
            let column = rtl ? count - 1 - i : i
            cell.frame = CGRect(x: CGFloat(column) * metrics.pitch, y: 0, width: metrics.cell, height: metrics.cell)
            cell.cornerRadius = metrics.radius
        }
        container.bounds.size = CGSize(width: metrics.width(columns: count), height: metrics.cell)
    }

    private func place(rows: [GridRow], metrics: GridMetrics) {
        for (index, row) in rows.enumerated() {
            rowLayers[row.id]?.frame = frameFor(index: index, count: rows.count, metrics: metrics)
        }
    }

    /// Rows are vertically centered in the view and aligned to its trailing edge.
    private func frameFor(index: Int, count: Int, metrics: GridMetrics) -> CGRect {
        let columns = state?.columns ?? 0
        let width = metrics.width(columns: columns)
        let top = ((bounds.height - metrics.height(rows: count)) / 2).rounded(.down)
        let x = (state?.rtl ?? false) ? 0 : bounds.width - width
        return CGRect(x: x, y: top + CGFloat(index) * metrics.pitch, width: width, height: metrics.cell)
    }
}
