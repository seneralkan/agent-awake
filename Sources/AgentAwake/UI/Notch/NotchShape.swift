import SwiftUI

/// The notch shape (design.md §5): flush with the top edge, concave 6pt flares into the top edge outside the stated
/// width, straight sides, rounded bottom corners. Only the path animates (width, height, bottom radius).
struct NotchShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var bottomRadius: CGFloat
    /// The notch's center in the shape's coordinate space.
    var centerX: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(width, height), bottomRadius) }
        set {
            width = newValue.first.first
            height = newValue.first.second
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let f = NotchLayout.flare
        let left = centerX - width / 2, right = centerX + width / 2
        let h = max(height, f + 1)
        let r = max(0, min(bottomRadius, (h - f), width / 2))
        var p = Path()
        p.move(to: CGPoint(x: left - f, y: 0))
        p.addArc(tangent1End: CGPoint(x: left, y: 0), tangent2End: CGPoint(x: left, y: f), radius: f)
        p.addLine(to: CGPoint(x: left, y: h - r))
        p.addArc(tangent1End: CGPoint(x: left, y: h), tangent2End: CGPoint(x: left + r, y: h), radius: r)
        p.addLine(to: CGPoint(x: right - r, y: h))
        p.addArc(tangent1End: CGPoint(x: right, y: h), tangent2End: CGPoint(x: right, y: h - r), radius: r)
        p.addLine(to: CGPoint(x: right, y: f))
        p.addArc(tangent1End: CGPoint(x: right, y: 0), tangent2End: CGPoint(x: right + f, y: 0), radius: f)
        p.closeSubpath()
        return p
    }
}
