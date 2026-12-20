import SwiftUI

/// Lime capsule CTA ("Let's go", "Delete all", "Start").
struct PicnicPrimaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .compactLabel(!fullWidth)
            .font(PicnicFont.button)
            .foregroundStyle(PicnicColor.onLime)
            .padding(.vertical, 16)
            .padding(.horizontal, 28)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Capsule(style: .continuous).fill(PicnicColor.lime))
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.resolve(Motion.snappy), value: configuration.isPressed)
    }
}

/// Glass capsule for secondary actions.
struct PicnicSecondaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .compactLabel(!fullWidth)
            .font(PicnicFont.button)
            .foregroundStyle(PicnicColor.textPrimary)
            .padding(.vertical, 16)
            .padding(.horizontal, 28)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .glassCapsule()
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.resolve(Motion.snappy), value: configuration.isPressed)
    }
}

private extension View {
    /// Compact (hugging) buttons keep their label on one line at its full width, so a squeezed row never
    /// breaks a word ("Continu" / "e"). Rows that may run out of room use `AdaptiveButtonRow`. Only when one
    /// line can't fit the screen at all (huge Dynamic Type) does the label wrap, between words.
    @ViewBuilder
    func compactLabel(_ enabled: Bool) -> some View {
        if enabled {
            ViewThatFits(in: .horizontal) {
                lineLimit(1).fixedSize(horizontal: true, vertical: false)
                lineLimit(3).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
        } else {
            self
        }
    }
}

/// Round glass icon button (action dock). `tint` colors the symbol. `filled` uses a solid tint background.
struct PicnicIconButtonStyle: ButtonStyle {
    var tint: Color = PicnicColor.textPrimary
    var size: CGFloat = 56
    var filled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(filled ? PicnicColor.onLime : tint)
            .frame(width: size, height: size)
            .background {
                if filled {
                    Circle().fill(tint)
                }
            }
            .modifier(ConditionalGlassCircle(enabled: !filled))
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.resolve(Motion.bouncy), value: configuration.isPressed)
    }
}

private struct ConditionalGlassCircle: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.glassCircle()
        } else {
            content
        }
    }
}

/// Small pill / chip ("Beach", "Dog", album chips).
struct PicnicChipButtonStyle: ButtonStyle {
    var isSelected: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PicnicFont.subheadline)
            .foregroundStyle(isSelected ? PicnicColor.onLime : PicnicColor.textPrimary)
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            .background {
                if isSelected {
                    Capsule(style: .continuous).fill(PicnicColor.lime)
                }
            }
            .modifier(ConditionalGlassCapsule(enabled: !isSelected))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Motion.resolve(Motion.snappy), value: configuration.isPressed)
    }
}

private struct ConditionalGlassCapsule: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.glassCapsule()
        } else {
            content
        }
    }
}

extension ButtonStyle where Self == PicnicPrimaryButtonStyle {
    static var picnicPrimary: PicnicPrimaryButtonStyle { PicnicPrimaryButtonStyle() }
    static func picnicPrimary(fullWidth: Bool) -> PicnicPrimaryButtonStyle { PicnicPrimaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == PicnicSecondaryButtonStyle {
    static var picnicSecondary: PicnicSecondaryButtonStyle { PicnicSecondaryButtonStyle() }
    static func picnicSecondary(fullWidth: Bool) -> PicnicSecondaryButtonStyle { PicnicSecondaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == PicnicIconButtonStyle {
    static var picnicIcon: PicnicIconButtonStyle { PicnicIconButtonStyle() }
    static func picnicIcon(tint: Color, size: CGFloat = 56, filled: Bool = false) -> PicnicIconButtonStyle {
        PicnicIconButtonStyle(tint: tint, size: size, filled: filled)
    }
}

extension ButtonStyle where Self == PicnicChipButtonStyle {
    static var picnicChip: PicnicChipButtonStyle { PicnicChipButtonStyle() }
    static func picnicChip(selected: Bool) -> PicnicChipButtonStyle { PicnicChipButtonStyle(isSelected: selected) }
}
