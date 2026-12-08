import AppKit
import SwiftUI

/// Off-screen renders for `--render-screenshot` (README images and visual checks without Screen Recording):
/// the notch states on a strip that looks like the top of a MacBook screen, the pill, and the menu bar panel.
/// Uses `NotchPreview` data only: never the live agents, `SleepGuard` or `pmset`.
@MainActor
enum NotchSnapshot {
    /// This Mac's notch (185 × 32); the shape takes its size from it like on screen.
    static let notchWidth: CGFloat = 185
    static let notchHeight: CGFloat = 32
    static let stripWidth: CGFloat = 760

    static func renderAll(to dir: URL) {
        let scene = NotchPreview.make()
        func model(_ lang: Language = .en) -> NotchModel {
            let model = NotchModel(monitor: scene.monitor, usage: scene.usage, guardian: nil, now: scene.now, isStatic: true)
            model.languageOverride = lang
            let counts = AwakeStatus.counts(scene.monitor.sessions)
            model.awakeOverride = AwakeStatus(sleepDisabled: true, onBattery: true, batteryPercent: 66, batteryFloor: 20,
                                              working: counts.working, needsYou: counts.needsYou)
            return model
        }
        let billing = scene.monitor.notchSessions.first { $0.id == "claude:demo-billing" }
        let renders: [(String, NotchModel, NotchSurface.Mode, Int?)] = [
            ("notch-collapsed", model(), .collapsed, nil),
            ("notch-peek", model(), .peek, 1),
            ("notch-expanded", model(), .expanded, nil),
            ("notch-needs-you", model(), .collapsed, nil),
            ("notch-peek-ar", model(.ar), .peek, nil),
        ]
        for (name, model, mode, hovered) in renders {
            if name == "notch-needs-you", let billing { model.live = LiveActivity.session(billing, at: scene.now) }
            let surface = NotchSurface(mode: mode, shown: true)
            surface.hoveredRow = hovered
            write(notchStrip(model: model, surface: surface), to: dir.appendingPathComponent("\(name).png"))
        }
        write(pillStrip(model: model()), to: dir.appendingPathComponent("notch-pill.png"))
        let desktops: [(String, DesktopWidgetSize, Language)] = [
            ("desktop-small", .small, .en), ("desktop-medium", .medium, .en), ("desktop-large", .large, .en),
            ("desktop-medium-ar", .medium, .ar),
        ]
        for (name, size, lang) in desktops {
            write(desktopTile(model: model(lang), size: size), to: dir.appendingPathComponent("\(name).png"))
        }
    }

    /// The desktop widget on a patch of wallpaper, 24pt around it.
    private static func desktopTile(model: NotchModel, size: DesktopWidgetSize) -> (AnyView, CGSize) {
        let widget = DesktopWidgetGeometry.size(size, rows: model.listSessions.count, usageBlocks: model.usageBlocks)
        let tile = CGSize(width: widget.width + 48, height: widget.height + 48)
        let view = ZStack {
            Color(hex: 0x262A33)
            DesktopWidgetView(model: model, surface: NotchSurface(mode: .expanded, shown: true), size: size)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
        }
        .frame(width: tile.width, height: tile.height)
        return (AnyView(view), tile)
    }

    // MARK: Strips

    private static func notchStrip(model: NotchModel, surface: NotchSurface) -> (AnyView, CGSize) {
        let window = NotchLayout.evenCeil(NotchLayout.openWidth(notchWidth: notchWidth) + 2 * NotchLayout.flare)
        let dims = NotchRootView.dims(model: model, surface: surface, notchWidth: notchWidth, notchHeight: notchHeight)
        let size = CGSize(width: stripWidth, height: max(dims.height + 24, notchHeight + 24))
        let view = ZStack(alignment: .topLeading) {
            ScreenTop(model: model, menuBarHeight: notchHeight, notchWidth: notchWidth, width: stripWidth)
            NotchRootView(model: model, surface: surface, notchWidth: notchWidth, notchHeight: notchHeight, centerX: window / 2)
                .frame(width: window, height: size.height)
                .offset(x: stripWidth / 2 - window / 2)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        return (AnyView(view), size)
    }

    private static func pillStrip(model: NotchModel) -> (AnyView, CGSize) {
        let size = CGSize(width: stripWidth, height: 24 + NotchLayout.pillBelowMenuBar + NotchLayout.pillHeight + 24)
        let view = ZStack(alignment: .top) {
            ScreenTop(model: model, menuBarHeight: 24, notchWidth: nil, width: stripWidth)
            PillView(model: model)
                .environment(\.layoutDirection, model.language.layoutDirection)
                .padding(.top, 24 + NotchLayout.pillBelowMenuBar)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        return (AnyView(view), size)
    }

    // MARK: Writing

    private static func write(_ content: (AnyView, CGSize), to url: URL) {
        guard let data = png(content.0, size: content.1) else { return }
        try? data.write(to: url)
    }

    /// Renders a SwiftUI view at @2x through its layer tree (which, unlike `cacheDisplay`, includes the `CALayer`
    /// cells).
    static func png(_ view: AnyView, size: CGSize, scale: CGFloat = 2) -> Data? {
        let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        CATransaction.flush()
        guard let layer = host.layer,
              let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // `render(in:)` draws the hosting view's flipped layer tree top-down; flip it into the bitmap's space.
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        guard let image = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = size
        return rep.representation(using: .png, properties: [:])
    }
}

/// A slice of the top of a screen: wallpaper, the menu bar with a few menus and the clock, and the hardware notch.
private struct ScreenTop: View {
    let model: NotchModel
    let menuBarHeight: CGFloat
    let notchWidth: CGFloat?
    let width: CGFloat

    var body: some View {
        let arabic = model.language == .ar
        let menus = arabic ? ["الطرفية", "تحرير", "عرض"] : ["Terminal", "Shell", "Edit", "View"]
        ZStack(alignment: .top) {
            Color(hex: 0x262A33)
            HStack(spacing: 16) {
                ForEach(Array(menus.enumerated()), id: \.offset) { index, title in
                    Text(title).fontWeight(index == 0 ? .medium : .regular)
                }
                Spacer()
                Text(clock).monospacedDigit()
            }
            .font(.system(size: 13))
            .foregroundStyle(Color(hex: 0xEEF0F5).opacity(0.78))
            .padding(.horizontal, 16)
            .frame(width: width, height: menuBarHeight)
            .background(Color(hex: 0x101218).opacity(0.55))
            .environment(\.layoutDirection, model.language.layoutDirection)
            if let notchWidth {
                UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8, style: .continuous)
                    .fill(Color.black)
                    .frame(width: notchWidth, height: menuBarHeight)
            }
        }
        .frame(width: width)
    }

    private var clock: String {
        let formatter = DateFormatter()
        formatter.locale = model.language.locale
        formatter.setLocalizedDateFormatFromTemplate(UsageText.uses24h ? "EEEdMMMHHmm" : "EEEdMMMhmm")
        return formatter.string(from: model.now)
    }
}
