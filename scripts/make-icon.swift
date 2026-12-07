// Renders the app icon into Resources/AppIcon.icns (1024px master: build/AppIcon-1024.png, copied to docs/icon.png).
// The icon: a dim ink tile (the screen at night), the notch hanging from its top edge to the center line in
// hardware black, and one amber cell in the notch's left part: an agent in your notch that needs you.
// Flat solid colors only (ink ramp + the one amber), no gradient or glow; the only shadow is a neutral contact shadow.
// Design notes: .claude/plans/v2/design.md section 14.
// Usage: swift scripts/make-icon.swift   (run from the project root)
import AppKit

let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// macOS icon grid: 824pt body centered on a 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Tile + contact shadow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
ctx.addPath(squircle); ctx.setFillColor(rgb(0x262B38)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()

// Notch: hangs from the tile's top edge to its center line, square shoulders (clipped by the tile's corner
// curve, as a real notch sits in the screen's rounded corner), rounded bottom corners.
let top: CGFloat = 924, notchW: CGFloat = 600, notchH: CGFloat = 412, bottomR: CGFloat = 160
let l = 512 - notchW / 2, r = 512 + notchW / 2, b = top - notchH
let notch = CGMutablePath()
notch.move(to: CGPoint(x: l, y: top + 1))
notch.addLine(to: CGPoint(x: l, y: b + bottomR))
notch.addQuadCurve(to: CGPoint(x: l + bottomR, y: b), control: CGPoint(x: l, y: b))
notch.addLine(to: CGPoint(x: r - bottomR, y: b))
notch.addQuadCurve(to: CGPoint(x: r, y: b + bottomR), control: CGPoint(x: r, y: b))
notch.addLine(to: CGPoint(x: r, y: top + 1))
notch.closeSubpath()
ctx.addPath(notch); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()

// The amber cell: the grid's cell shape (corner radius 25% of the side, like 6pt / 1.5), the same distance
// from the notch's left side, top and bottom, i.e. where the collapsed notch draws its first cell.
let side: CGFloat = 184
let inset = (notchH - side) / 2
let cell = CGRect(x: l + inset, y: top - notchH / 2 - side / 2, width: side, height: side)
ctx.addPath(CGPath(roundedRect: cell, cornerWidth: side / 4, cornerHeight: side / 4, transform: nil))
ctx.setFillColor(rgb(0xE0A84A)); ctx.fillPath()
ctx.restoreGState()

// Write iconset and convert.
let master = NSBitmapImageRep(cgImage: ctx.makeImage()!)
let iconset = URL(fileURLWithPath: "build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try! master.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/AppIcon-1024.png"))

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: master.cgImage!, size: NSSize(width: size, height: size))
            .draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
