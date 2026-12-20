import UIKit

/// Haptic feedback helper. All calls are no-ops when the user turns haptics off in Settings.
/// For declarative use, SwiftUI's `.sensoryFeedback(_:trigger:)` is fine too. Gate it with `Haptics.isEnabled`.
@MainActor
enum Haptics {
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: AppSettings.Key.hapticsEnabled) as? Bool ?? true
    }

    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private static let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private static let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    /// Call this when a gesture starts so the first haptic fires without delay.
    static func prepare() {
        guard isEnabled else { return }
        lightImpact.prepare()
        selectionGenerator.prepare()
        notificationGenerator.prepare()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light, intensity: CGFloat = 1) {
        guard isEnabled else { return }
        let generator: UIImpactFeedbackGenerator
        switch style {
        case .medium: generator = mediumImpact
        case .rigid, .heavy: generator = rigidImpact
        case .soft: generator = softImpact
        default: generator = lightImpact
        }
        generator.impactOccurred(intensity: intensity)
    }

    /// Swipe crossed the keep/archive threshold.
    static func threshold() { impact(.light) }
    /// Swipe committed.
    static func success() { notify(.success) }
    static func warning() { notify(.warning) }
    static func error() { notify(.error) }
    /// Undo, picker changes.
    static func selection() {
        guard isEnabled else { return }
        selectionGenerator.selectionChanged()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(type)
    }
}
