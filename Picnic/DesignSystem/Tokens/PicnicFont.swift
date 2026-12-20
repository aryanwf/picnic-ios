import SwiftUI
import UIKit

/// Typography helpers. Instrument Serif is for display moments and Instrument Sans is for UI.
/// Both are bundled (OFL). If a font is missing, the helpers fall back to the system serif or default design.
enum PicnicFont {
    enum Name {
        static let serifRegular = "InstrumentSerif-Regular"
        static let serifItalic = "InstrumentSerif-Italic"
        static let sansRegular = "InstrumentSans-Regular"
        static let sansMedium = "InstrumentSans-Medium"
        static let sansSemiBold = "InstrumentSans-SemiBold"
        static let sansBold = "InstrumentSans-Bold"
    }

    enum Weight {
        case regular, medium, semibold, bold

        var fontName: String {
            switch self {
            case .regular: return Name.sansRegular
            case .medium: return Name.sansMedium
            case .semibold: return Name.sansSemiBold
            case .bold: return Name.sansBold
            }
        }

        var systemWeight: Font.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            }
        }
    }

    /// Editorial serif for headlines and big numbers (34–64 pt in the spec).
    static func display(_ size: CGFloat, italic: Bool = false, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        let name = italic ? Name.serifItalic : Name.serifRegular
        if isAvailable(name) {
            return .custom(name, size: size, relativeTo: style)
        }
        let base = Font.system(size: size, weight: .regular, design: .serif)
        return italic ? base.italic() : base
    }

    /// UI text (body, buttons, labels). Scales with Dynamic Type relative to `style`.
    static func ui(_ size: CGFloat, weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        if isAvailable(weight.fontName) {
            return .custom(weight.fontName, size: size, relativeTo: style)
        }
        return .system(size: size, weight: weight.systemWeight, design: .default)
    }

    /// Numbers for counters. Pair with `.contentTransition(.numericText())`.
    static func number(_ size: CGFloat, weight: Weight = .semibold, relativeTo style: Font.TextStyle = .title) -> Font {
        ui(size, weight: weight, relativeTo: style).monospacedDigit()
    }

    // MARK: Scale presets
    static var hero: Font { display(64, relativeTo: .largeTitle) }
    static var heroItalic: Font { display(64, italic: true, relativeTo: .largeTitle) }
    static var displayLarge: Font { display(48, relativeTo: .largeTitle) }
    static var displayMedium: Font { display(34, relativeTo: .title) }
    static var displaySmall: Font { display(28, relativeTo: .title2) }
    static var title: Font { ui(22, weight: .semibold, relativeTo: .title2) }
    static var headline: Font { ui(17, weight: .semibold, relativeTo: .headline) }
    static var body: Font { ui(17, relativeTo: .body) }
    static var callout: Font { ui(16, relativeTo: .callout) }
    static var subheadline: Font { ui(15, relativeTo: .subheadline) }
    static var footnote: Font { ui(13, relativeTo: .footnote) }
    static var caption: Font { ui(12, weight: .medium, relativeTo: .caption) }
    /// Small caps-style label under big numbers ("FREED", "DAY STREAK").
    static var label: Font { ui(12, weight: .semibold, relativeTo: .caption) }
    static var button: Font { ui(17, weight: .semibold, relativeTo: .headline) }
    static var wordmark: Font { ui(28, weight: .semibold, relativeTo: .title) }

    private static var cache: [String: Bool] = [:]
    private static let lock = NSLock()

    static func isAvailable(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[name] { return cached }
        let available = UIFont(name: name, size: 12) != nil
        cache[name] = available
        return available
    }
}

extension View {
    /// Display headline style: serif, tight tracking.
    func picnicDisplay(_ size: CGFloat = 48, italic: Bool = false) -> some View {
        font(PicnicFont.display(size, italic: italic))
            .tracking(-size * 0.01)
            .foregroundStyle(PicnicColor.textPrimary)
    }

    /// Small uppercase label ("FREED", "SORTED").
    func picnicLabel() -> some View {
        font(PicnicFont.label)
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(PicnicColor.textSecondary)
    }
}
