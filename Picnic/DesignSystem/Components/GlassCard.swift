import SwiftUI

/// Glass panel: ultra-thin material + a faint white gradient + hairline stroke, like the site's
/// `linear-gradient(180deg, #ffffff14, #ffffff0a)` cards.
struct GlassCard<Content: View>: View {
    var cornerRadius: CGFloat = Radius.card
    var padding: CGFloat = Spacing.md
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .glassBackground(cornerRadius: cornerRadius)
    }
}

/// Background-only variant, for custom layouts.
struct GlassBackground: ViewModifier {
    var cornerRadius: CGFloat
    var shape: GlassShape

    enum GlassShape { case rounded, capsule, circle }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch shape {
        case .rounded:
            content.background { glass(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)) }
        case .capsule:
            content.background { glass(Capsule(style: .continuous)) }
        case .circle:
            content.background { glass(Circle()) }
        }
    }

    private func glass<S: InsettableShape>(_ shape: S) -> some View {
        shape
            .fill(.ultraThinMaterial)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay { shape.strokeBorder(PicnicColor.stroke, lineWidth: 1) }
    }
}

extension View {
    /// Wraps the view in a padded glass card.
    func glassCard(cornerRadius: CGFloat = Radius.card, padding: CGFloat = Spacing.md) -> some View {
        self.padding(padding).glassBackground(cornerRadius: cornerRadius)
    }

    /// Adds a glass background without padding.
    func glassBackground(cornerRadius: CGFloat = Radius.card) -> some View {
        modifier(GlassBackground(cornerRadius: cornerRadius, shape: .rounded))
    }

    func glassCapsule() -> some View {
        modifier(GlassBackground(cornerRadius: 0, shape: .capsule))
    }

    func glassCircle() -> some View {
        modifier(GlassBackground(cornerRadius: 0, shape: .circle))
    }
}
