import SwiftUI
import UIKit

/// "Midnight Picnic" color tokens. Dark-first, with a light variant where the spec defines one.
/// Use these instead of raw colors, e.g. `.foregroundStyle(PicnicColor.lime)`.
enum PicnicColor {
    // MARK: Surfaces
    static let bg = Color(dark: 0x0A0A0A, light: 0xFCFCF8)
    static let surface = Color(dark: 0x16151A, light: 0xFFFFFF)
    /// Fill for floating glass controls. Layer it over `.ultraThinMaterial`.
    static let surfaceGlass = Color(dark: 0xFFFFFF, darkAlpha: 0.08, light: 0x000000, lightAlpha: 0.04)
    static let stroke = Color(dark: 0xFFFFFF, darkAlpha: 0.10, light: 0x0A0A0A, lightAlpha: 0.08)

    // MARK: Text
    static let textPrimary = Color(dark: 0xFFFFFF, light: 0x0A0A0A)
    static let textSecondary = Color(dark: 0xFFFFFF, darkAlpha: 0.60, light: 0x0A0A0A, lightAlpha: 0.60)
    static let textTertiary = Color(dark: 0xFFFFFF, darkAlpha: 0.30, light: 0x0A0A0A, lightAlpha: 0.35)
    /// Text drawn on top of lime (always near-black).
    static let onLime = Color(hex: 0x0A0A0A)

    // MARK: Semantic accents
    /// Brand / CTA acid lime.
    static let lime = Color(dark: 0xDAFF1D, light: 0xB8D900)
    /// Right swipe (keep).
    static let keep = Color(dark: 0x44FD4D, light: 0x16B82A)
    /// Left swipe (archive).
    static let archive = Color(dark: 0xF6677E, light: 0xE0435C)
    /// Double-tap heart.
    static let favorite = Color(dark: 0xF7B4D4, light: 0xE57FB0)
    /// Swipe-up album tray.
    static let album = Color(dark: 0xAF78F5, light: 0x7438FF)

    // MARK: Glows / brand palette (not adaptive)
    static let glowViolet = Color(hex: 0x7438FF)
    static let glowDeep = Color(hex: 0x10002E)
    static let aubergine = Color(hex: 0x10002E)
    static let aubergineMid = Color(hex: 0x200849)
    static let violet = Color(hex: 0x7438FF)
    static let lavender = Color(hex: 0xAF78F5)
    static let orchid = Color(hex: 0xE89EFA)
    static let pink = Color(hex: 0xF7B4D4)
    static let coral = Color(hex: 0xF6677E)
    static let green = Color(hex: 0x44FD4D)
    static let limeRaw = Color(hex: 0xDAFF1D)
    static let offWhite = Color(hex: 0xFCFCF8)

    /// Confetti / celebration palette.
    static let celebration: [Color] = [limeRaw, violet, pink, orchid]
}

extension Color {
    /// `Color(hex: 0xDAFF1D)`
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// A color that adapts to the current light/dark appearance.
    init(dark: UInt32, darkAlpha: CGFloat = 1, light: UInt32, lightAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light
                ? UIColor(hex: light, alpha: lightAlpha)
                : UIColor(hex: dark, alpha: darkAlpha)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
