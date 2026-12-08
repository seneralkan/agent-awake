// Renders the v2 app icon candidates (flat, one idea each, no gradient / glow / sparkle) as 1024px PNGs,
// plus menu bar template icons (idle and awake, 20x18pt @2x) and a preview sheet for judging small sizes.
// Round 2: refined variants of candidate A (candidate-a1/a2/a3.png) and their own sheet (preview-a.png).
// Final: a2 with the lamp as a square grid cell (final.png) and its sheet (preview-final.png). final.png is the
// same drawing scripts/make-icon.swift ships; keep the two in sync.
// The menu bar icon is decided (v1's crescent + `>_`); the menu bar drawings below are kept for reference only.
// Does NOT touch Resources/AppIcon.icns, docs/icon.png or scripts/make-icon.swift.
//
// Usage (from the project root):
//   swift .claude/plans/v2/design/icon/make-icon-v2.swift [output-dir]
// Default output dir: .claude/plans/v2/design/icon
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".claude/plans/v2/design/icon")
try! FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// Palette: the v1 Theme ink ramp + its one amber accent. Nothing else.
enum Ink {
    static let notch: UInt32 = 0x000000     // hardware black
    static let deepest: UInt32 = 0x07080D
    static let page: UInt32 = 0x0B0D14
    static let card: UInt32 = 0x11141C
    static let raised: UInt32 = 0x1A1E28
    static let text: UInt32 = 0xEEF0F5
    static let secondary: UInt32 = 0xA3A9B8
    static let muted: UInt32 = 0x7A8296
    static let accent: UInt32 = 0xE0A84A
}

func context(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func writePNG(_ image: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(name))
    print("Wrote \(outDir.appendingPathComponent(name).path)")
}

/// The notch silhouette hanging from `top` (y-up coordinates): concave flares into the top edge,
/// straight sides, rounded bottom corners. Same construction the app's NotchShape should use.
func notchPath(centerX cx: CGFloat, top: CGFloat, width w: CGFloat, height h: CGFloat,
               bottomRadius rb: CGFloat, flare rf: CGFloat) -> CGPath {
    let l = cx - w / 2, r = cx + w / 2, b = top - h
    let p = CGMutablePath()
    p.move(to: CGPoint(x: l - rf, y: top))
    p.addQuadCurve(to: CGPoint(x: l, y: top - rf), control: CGPoint(x: l, y: top))
    p.addLine(to: CGPoint(x: l, y: b + rb))
    p.addQuadCurve(to: CGPoint(x: l + rb, y: b), control: CGPoint(x: l, y: b))
    p.addLine(to: CGPoint(x: r - rb, y: b))
    p.addQuadCurve(to: CGPoint(x: r, y: b + rb), control: CGPoint(x: r, y: b))
    p.addLine(to: CGPoint(x: r, y: top - rf))
    p.addQuadCurve(to: CGPoint(x: r + rf, y: top), control: CGPoint(x: r, y: top))
    p.closeSubpath()
    return p
}

func circle(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ color: CGColor) {
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}

// MARK: - App icon tile

// macOS icon grid: 824pt body centered on a 1024 canvas (same as scripts/make-icon.swift).
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

/// Flat tile + neutral contact shadow (the only shadow: the icon is an object on the Dock).
func icon(tile: UInt32, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = context(1024, 1024)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
    ctx.addPath(squircle); ctx.setFillColor(rgb(tile)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    draw(ctx)
    ctx.restoreGState()
    return ctx.makeImage()!
}

// A — "Lamp in the notch". The tile is the screen at night, dimmed to the ink ramp; the notch hangs from its
// top edge in hardware black, widened the way AgentAwake widens it, with one amber lamp in the left wing:
// an agent living in the notch. The lamp sits where the collapsed notch draws its first glyph.
let candidateA = icon(tile: 0x262B38) { ctx in
    let top: CGFloat = 924
    ctx.addPath(notchPath(centerX: 512, top: top, width: 452, height: 212, bottomRadius: 84, flare: 30))
    ctx.setFillColor(rgb(Ink.notch)); ctx.fillPath()
    circle(ctx, CGPoint(x: 512 - 452 / 2 + 112, y: top - 106), 46, rgb(Ink.accent))
}

// A refinements (a1–a3). Same idea as A with fewer, bigger parts, tuned for 32px and below.
// Each is exactly three flat shapes: tile, black notch, amber lamp. Compared with A they drop the flares
// (at icon scale they were clipped by the tile corners into nubs, and invisible below 128px), grow the notch,
// and size the lamp so it is still a 2–3px dot at 16px.

/// A notch hanging from the tile's top edge with square shoulders and rounded bottom corners. When it is
/// wider than the tile's straight top edge (452), its shoulders follow the tile's corner curve.
/// The lamp sits in the left wing, the same distance from the notch's left side, top and bottom.
func notchIcon(width w: CGFloat, height h: CGFloat, bottomRadius rb: CGFloat, lampRadius lr: CGFloat) -> CGImage {
    icon(tile: 0x262B38) { ctx in
        let top: CGFloat = 924
        ctx.addPath(notchPath(centerX: 512, top: top + 1, width: w, height: h + 1, bottomRadius: rb, flare: 0))
        ctx.setFillColor(rgb(Ink.notch)); ctx.fillPath()
        let inset = h / 2 - lr
        circle(ctx, CGPoint(x: 512 - w / 2 + inset + lr, y: top - h / 2), lr, rgb(Ink.accent))
    }
}

// a1 — "Wider notch": A's composition, the notch filling the tile's straight top edge, a lamp 1.4x A's.
let candidateA1 = notchIcon(width: 512, height: 300, bottomRadius: 112, lampRadius: 64)

// a2 — "Notch to the middle": the notch hangs to the tile's center line, so the tile reads as two equal
// halves (notch above, screen below) instead of a small tab over an empty field. Lamp twice A's size.
let candidateA2 = notchIcon(width: 600, height: 412, bottomRadius: 160, lampRadius: 92)

// a3 — "Close-up": the notch seen from closer, the screen reduced to a band around it.
// Strongest silhouette at 16–32px; the trade-off is that it reads less like a notch and more like a window.
let candidateA3 = notchIcon(width: 648, height: 492, bottomRadius: 200, lampRadius: 104)

// B — "Lid closed, still awake". Front view of a closed MacBook on the ink night-shift tile,
// with the front-edge indicator lamp lit and steady (the old sleep light, but it is not breathing).
let candidateB = icon(tile: Ink.card) { ctx in
    // Lid (upper slab) and base (lower slab), two steps of the ramp.
    let lid = CGRect(x: 232, y: 452, width: 560, height: 40)
    let base = CGRect(x: 192, y: 388, width: 640, height: 64)
    ctx.addPath(CGPath(roundedRect: lid, cornerWidth: 16, cornerHeight: 16, transform: nil))
    ctx.setFillColor(rgb(Ink.secondary)); ctx.fillPath()
    let baseShape = CGMutablePath()
    baseShape.addRoundedRect(in: base, cornerWidth: 28, cornerHeight: 28)
    ctx.addPath(baseShape); ctx.setFillColor(rgb(Ink.text)); ctx.fillPath()
    // Thumb recess in the base front edge.
    ctx.addPath(CGPath(roundedRect: CGRect(x: 452, y: 424, width: 120, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.setFillColor(rgb(Ink.secondary)); ctx.fillPath()
    // Lamp above the closed machine.
    circle(ctx, CGPoint(x: 512, y: 640), 44, rgb(Ink.accent))
}

// C — "v1, flattened". Keeps v1's moon + prompt for continuity, minus every slop sign:
// no purple gradient, no stars, no radial glow, no neon glow, one flat amber, one flat ink white.
let candidateC = icon(tile: Ink.card) { ctx in
    let moonCenter = CGPoint(x: 630, y: 640), moonR: CGFloat = 176
    let moonRect = CGRect(x: moonCenter.x - moonR, y: moonCenter.y - moonR, width: moonR * 2, height: moonR * 2)
    ctx.saveGState()
    ctx.addRect(body)
    ctx.addEllipse(in: moonRect.offsetBy(dx: -92, dy: 66))
    ctx.clip(using: .evenOdd)
    ctx.addEllipse(in: moonRect); ctx.setFillColor(rgb(Ink.accent)); ctx.fillPath()
    ctx.restoreGState()
    ctx.setStrokeColor(rgb(Ink.text))
    ctx.setLineWidth(52); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: 260, y: 420))
    ctx.addLine(to: CGPoint(x: 380, y: 330))
    ctx.addLine(to: CGPoint(x: 260, y: 240))
    ctx.strokePath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 430, y: 214, width: 172, height: 52), cornerWidth: 26, cornerHeight: 26, transform: nil))
    ctx.setFillColor(rgb(Ink.text)); ctx.fillPath()
}

// MARK: - Menu bar template icons (20x18pt drawn at @2x = 40x36px, black + alpha only)

func menubar(_ draw: (CGContext) -> Void) -> CGImage {
    let ctx = context(40, 36)
    ctx.scaleBy(x: 2, y: 2) // draw in points
    ctx.setFillColor(rgb(0x000000)); ctx.setStrokeColor(rgb(0x000000))
    draw(ctx)
    return ctx.makeImage()!
}

// A: the notch shape. Idle = outline only. Awake = filled, lamp knocked out in the left wing.
func menuA(awake: Bool) -> CGImage {
    menubar { ctx in
        // A wide, shallow notch reads as "notch"; a tall one reads as a cup.
        if awake {
            ctx.addPath(notchPath(centerX: 10, top: 14, width: 18, height: 8, bottomRadius: 4, flare: 0)); ctx.fillPath()
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: 3.2, y: 8.2, width: 3.6, height: 3.6))
            ctx.setBlendMode(.normal)
        } else {
            ctx.setLineWidth(1.5); ctx.setLineJoin(.round)
            ctx.addPath(notchPath(centerX: 10, top: 14, width: 17, height: 7.25, bottomRadius: 3.5, flare: 0))
            ctx.strokePath()
        }
        // The screen's top edge the notch hangs from.
        ctx.fill(CGRect(x: 0, y: 14, width: 20, height: 1.5))
    }
}

// B: closed lid (two slabs). Idle = hollow lamp. Awake = lamp lit.
func menuB(awake: Bool) -> CGImage {
    menubar { ctx in
        ctx.addPath(CGPath(roundedRect: CGRect(x: 2.5, y: 5, width: 15, height: 1.6), cornerWidth: 0.8, cornerHeight: 0.8, transform: nil))
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: CGRect(x: 1, y: 2, width: 18, height: 2.4), cornerWidth: 1.2, cornerHeight: 1.2, transform: nil))
        ctx.fillPath()
        let lamp = CGRect(x: 7.25, y: 9.25, width: 5.5, height: 5.5)
        if awake {
            ctx.fillEllipse(in: lamp)
        } else {
            ctx.setLineWidth(1.5); ctx.strokeEllipse(in: lamp.insetBy(dx: 0.75, dy: 0.75))
        }
    }
}

// C: v1's glyph (crescent; plus a prompt while sleep is blocked), redrawn here for the comparison.
func menuC(awake: Bool) -> CGImage {
    menubar { ctx in
        let moon = awake ? CGRect(x: 8.5, y: 6.5, width: 10.5, height: 10.5) : CGRect(x: 3.5, y: 2, width: 14, height: 14)
        let cut = moon.offsetBy(dx: -moon.width * 0.36, dy: moon.height * 0.26).insetBy(dx: 0.4, dy: 0.4)
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: 20, height: 18)); ctx.addEllipse(in: cut)
        ctx.clip(using: .evenOdd)
        ctx.fillEllipse(in: moon)
        ctx.restoreGState()
        if awake {
            ctx.setLineWidth(1.9); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.move(to: CGPoint(x: 1.8, y: 10)); ctx.addLine(to: CGPoint(x: 5.6, y: 6.8)); ctx.addLine(to: CGPoint(x: 1.8, y: 3.6))
            ctx.strokePath()
            ctx.addPath(CGPath(roundedRect: CGRect(x: 7.6, y: 2.7, width: 5.4, height: 1.9), cornerWidth: 0.95, cornerHeight: 0.95, transform: nil))
            ctx.fillPath()
        }
    }
}

// MARK: - Output

let candidates: [(String, CGImage, (Bool) -> CGImage)] = [
    ("a", candidateA, menuA), ("b", candidateB, menuB), ("c", candidateC, menuC),
]

for (id, image, menu) in candidates {
    writePNG(image, "candidate-\(id).png")
    writePNG(menu(false), "candidate-\(id)-menubar-idle@2x.png")
    writePNG(menu(true), "candidate-\(id)-menubar-awake@2x.png")
}

// Preview sheet: each candidate at 256 / 64 / 32 / 16pt (drawn @2x) on a dark and a light desktop,
// and its menu bar icons tinted as macOS would on a light and a dark menu bar.
func tinted(_ template: CGImage, _ color: CGColor) -> CGImage {
    let ctx = context(template.width, template.height)
    let r = CGRect(x: 0, y: 0, width: template.width, height: template.height)
    ctx.clip(to: r, mask: template)
    ctx.setFillColor(color); ctx.fill(r)
    return ctx.makeImage()!
}

let rowH = 640
let halfW = 936 // 40 + 512 + 40 + 128 + 40 + 64 + 40 + 32 + 40
let sheetW = 2 * halfW + 300
let sheet = context(sheetW, rowH * candidates.count)
sheet.interpolationQuality = .high
for (row, (_, image, menu)) in candidates.enumerated() {
    let y0 = CGFloat(rowH * (candidates.count - 1 - row))
    let half = CGFloat(halfW)
    for (i, bg) in [UInt32(0x1E1F24), 0xECEDF0].enumerated() {
        let x0 = CGFloat(i) * half
        sheet.setFillColor(rgb(bg)); sheet.fill(CGRect(x: x0, y: y0, width: half, height: CGFloat(rowH)))
        var x = x0 + 40
        for s in [512, 128, 64, 32] {
            sheet.draw(image, in: CGRect(x: x, y: y0 + 64, width: CGFloat(s), height: CGFloat(s)))
            x += CGFloat(s) + 40
        }
    }
    // Menu bar strips.
    let mx = 2 * half
    for (i, (bar, ink)) in [(UInt32(0xF2F2F4), UInt32(0x1D1D1F)), (0x2A2B30, 0xF5F5F7)].enumerated() {
        let by = y0 + CGFloat(rowH) - 120 - CGFloat(i) * 140
        sheet.setFillColor(rgb(bar)); sheet.fill(CGRect(x: mx, y: by, width: 300, height: 88))
        for (j, awake) in [false, true].enumerated() {
            let img = tinted(menu(awake), rgb(ink))
            // 20x18pt at 2x = 40x36px; drawn here at 2x of that for visibility.
            sheet.draw(img, in: CGRect(x: mx + 40 + CGFloat(j) * 120, y: by + 8, width: 80, height: 72))
        }
    }
}
writePNG(sheet.makeImage()!, "preview.png")

// MARK: - A family: refined variants and their sheet

let aFamily: [(String, CGImage)] = [("a", candidateA), ("a1", candidateA1), ("a2", candidateA2), ("a3", candidateA3)]
for (id, image) in aFamily where id != "a" {
    writePNG(image, "candidate-\(id).png")
}

// preview-a.png: one row per variant (A first, for reference) at 512 / 128 / 64 / 32 / 16px on a dark and a
// light desktop. The 32 and 16 cells are drawn at true pixel size and again at 4x nearest-neighbor to its
// right, zoomed to 128px nearest-neighbor, so the pixels Finder and the menu bar's app list show can be judged.
let sizes = [512, 128, 64, 32, 16]
let aRowH = 592
let aHalfW = 40 + sizes.reduce(0) { $0 + $1 + 40 } + 2 * (128 + 40) // + the two 4x zooms
let aSheet = context(2 * aHalfW, aRowH * aFamily.count)
for (row, (_, image)) in aFamily.enumerated() {
    let y0 = CGFloat(aRowH * (aFamily.count - 1 - row))
    for (i, bg) in [UInt32(0x1E1F24), 0xECEDF0].enumerated() {
        let x0 = CGFloat(i * aHalfW)
        aSheet.setFillColor(rgb(bg)); aSheet.fill(CGRect(x: x0, y: y0, width: CGFloat(aHalfW), height: CGFloat(aRowH)))
        var x = x0 + 40
        for s in sizes {
            // Downscale in one high-quality step, like the icns renditions, then place it.
            let small = context(s, s)
            small.interpolationQuality = .high
            small.draw(image, in: CGRect(x: 0, y: 0, width: s, height: s))
            let rendition = small.makeImage()!
            aSheet.interpolationQuality = .high
            aSheet.draw(rendition, in: CGRect(x: x, y: y0 + 40, width: CGFloat(s), height: CGFloat(s)))
            x += CGFloat(s) + 40
            if s <= 32 {
                aSheet.interpolationQuality = .none
                aSheet.draw(rendition, in: CGRect(x: x, y: y0 + 40, width: 128, height: 128))
                x += 128 + 40
            }
        }
    }
}
writePNG(aSheet.makeImage()!, "preview-a.png")

// MARK: - Final: a2 with a square cell

// a2's notch, with the round lamp replaced by the grid's cell: a square with corners at 25% of its side
// (the 6pt cell's 1.5 radius). Same side as a2's lamp diameter (184) and the same placement rule.
// A strip of 2–3 ink cells leading into the amber one was tried and dropped: at 16px it smears into a bar.
let final = icon(tile: 0x262B38) { ctx in
    let top: CGFloat = 924, w: CGFloat = 600, h: CGFloat = 412, side: CGFloat = 184
    ctx.addPath(notchPath(centerX: 512, top: top + 1, width: w, height: h + 1, bottomRadius: 160, flare: 0))
    ctx.setFillColor(rgb(Ink.notch)); ctx.fillPath()
    let inset = (h - side) / 2
    let cell = CGRect(x: 512 - w / 2 + inset, y: top - h / 2 - side / 2, width: side, height: side)
    ctx.addPath(CGPath(roundedRect: cell, cornerWidth: side / 4, cornerHeight: side / 4, transform: nil))
    ctx.setFillColor(rgb(Ink.accent)); ctx.fillPath()
}
writePNG(final, "final.png")

// preview-final.png: the final icon at 1024 / 512 / 128 / 64 / 32 / 16px on a dark (top) and a light (bottom)
// desktop; the 32 and 16px renditions are repeated at 128px nearest-neighbor to judge their pixels.
let fSizes = [1024, 512, 128, 64, 32, 16]
let fRowH = 1024 + 80
let fW = 40 + fSizes.reduce(0) { $0 + $1 + 40 } + 2 * (128 + 40)
let fSheet = context(fW, 2 * fRowH)
for (i, bg) in [UInt32(0x1E1F24), 0xECEDF0].enumerated() {
    let y0 = CGFloat((1 - i) * fRowH)
    fSheet.setFillColor(rgb(bg)); fSheet.fill(CGRect(x: 0, y: y0, width: CGFloat(fW), height: CGFloat(fRowH)))
    var x: CGFloat = 40
    for s in fSizes {
        let small = context(s, s)
        small.interpolationQuality = .high
        small.draw(final, in: CGRect(x: 0, y: 0, width: s, height: s))
        let rendition = small.makeImage()!
        fSheet.interpolationQuality = .high
        fSheet.draw(rendition, in: CGRect(x: x, y: y0 + 40, width: CGFloat(s), height: CGFloat(s)))
        x += CGFloat(s) + 40
        if s <= 32 {
            fSheet.interpolationQuality = .none
            fSheet.draw(rendition, in: CGRect(x: x, y: y0 + 40, width: 128, height: 128))
            x += 128 + 40
        }
    }
}
writePNG(fSheet.makeImage()!, "preview-final.png")
