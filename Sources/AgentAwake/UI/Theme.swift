import AppKit
import SwiftUI

// MARK: - Theme (quiet night-shift panel: ink neutrals, amber only for what concerns the user)

/// Color tokens (design.md §3). Shared by the menu bar panel and the notch.
enum Theme {
    /// Notch shape and pill fill. Pure black, so it merges with the hardware. Never `page` here.
    static let notch = Color.black
    /// Page / panel fill (ink ramp).
    static let page = Color(hex: 0x0B0D14)
    /// Raised card surface.
    static let card = Color(hex: 0x11141C)
    /// Hovered row, segment track, inputs.
    static let raised = Color(hex: 0x1A1E28)
    /// Hairline borders.
    static let stroke = Color(hex: 0xEEF0F5).opacity(0.08)
    /// Ring and bar tracks, and `cell0`.
    static let track = Color(hex: 0xEEF0F5).opacity(0.12)
    /// Primary text.
    static let text = Color(hex: 0xEEF0F5)
    /// Secondary text.
    static let secondary = Color(hex: 0xA3A9B8)
    /// Muted text and icons.
    static let muted = Color(hex: 0x7A8296)
    /// Amber means "you": something that needs the user, a usage window at 80% or more, and the user's own
    /// selections (switch on, selected segment, primary button). Never "working": working is `text` (ink white).
    static let accent = Color(hex: 0xE0A84A)
    /// Dark ink on accent fills.
    static let onAccent = Color(hex: 0x1A1408)
    /// Semantic: failed or stuck cell, usage at 95% or more, errors, battery floor.
    static let danger = Color(hex: 0xE5484D)
    /// Semantic: setup step done. Never in the grid.
    static let positive = Color(hex: 0x4CC38A)

    /// Ink steps `cell0`…`cell4` (design.md §3 cell ramp).
    static let cell: [Color] = [track, Color(hex: 0x434A5A), muted, Color(hex: 0xB3B9C6), text]

    /// Fill for a usage figure: secondary under 80%, amber from 80%, danger from 95%.
    static func usage(_ percent: Double) -> Color {
        percent >= 95 ? danger : percent >= 80 ? accent : secondary
    }
}

/// The same tokens as `CGColor`s, for the `CALayer` cells.
enum CellColors {
    static func ink(_ step: Int, increasedContrast: Bool = false) -> CGColor {
        switch step {
        case ...0: CGColor(srgbRed: 0xEE / 255, green: 0xF0 / 255, blue: 0xF5 / 255, alpha: increasedContrast ? 0.20 : 0.12)
        case 1: rgb(0x434A5A)
        case 2: rgb(0x7A8296)
        case 3: rgb(0xB3B9C6)
        default: rgb(0xEEF0F5)
        }
    }

    static let accent = rgb(0xE0A84A)
    static let danger = rgb(0xE5484D)

    static func color(_ cell: ActivityTimeline.Cell, increasedContrast: Bool = false) -> CGColor {
        switch cell {
        case .ink(let step): ink(step, increasedContrast: increasedContrast)
        case .needsYou: accent
        case .danger: danger
        }
    }

    static func rgb(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Motion (design.md §7)

/// One curve everywhere, `cubic-bezier(0.22, 1, 0.36, 1)`, no springs and no overshoot.
enum Motion {
    static func ease(_ seconds: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: seconds) }
    static let feedback = 0.16, peek = 0.24, expand = 0.36, close = 0.24, liveHold = 3.0
    static let cellStep = 0.16, cellShift = 0.24
    /// Content inside a growing shape: fades in and rises 6pt, starting 80 ms after the path, rows 40 ms apart.
    static let contentDelay = 0.08, rowStagger = 0.04, rise: CGFloat = 6

    static var timing: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1) }
}

// MARK: - Type (design.md §4)

/// SF Pro for the interface, SF Mono for figures and Latin meta. Arabic gets +1pt on every SF Pro role and never
/// SF Mono on Arabic words (design.md §10).
struct Typo {
    let lang: Language

    var isArabic: Bool { lang == .ar }

    func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size + (isArabic ? 1 : 0), weight: weight)
    }

    /// SF Mono for Latin-only text (tool names, `5h`, percentages).
    func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Figures that carry localized words (durations, countdowns): SF Mono in Latin scripts, the system font with
    /// tabular digits in Arabic.
    func figure(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        isArabic ? .system(size: size + 1, weight: weight).monospacedDigit() : mono(size, weight)
    }
}

extension String {
    /// First-strong isolate, for Latin runs (folder and tool names) inside right-to-left text.
    var isolated: String { "\u{2068}\(self)\u{2069}" }
    /// Left-to-right isolate, for figures with signs or percent and `+N`.
    var ltrIsolated: String { "\u{2066}\(self)\u{2069}" }
}
