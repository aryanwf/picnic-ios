import SwiftUI
import UIKit

/// Motion tokens: springy, tactile and celebratory, never slow.
/// Every helper respects Reduce Motion (and Gentle Mode via `Motion.isReduced`) and falls back to a short cross-fade.
enum Motion {
    /// Card release / snap back (spec: response 0.35, damping 0.72).
    static let card = Animation.spring(response: 0.35, dampingFraction: 0.72)
    /// Quick UI feedback (buttons, toggles).
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.8)
    /// Bouncy celebratory pop (heart burst, badges).
    static let bouncy = Animation.spring(response: 0.4, dampingFraction: 0.55)
    /// Soft layout changes.
    static let smooth = Animation.easeInOut(duration: 0.3)
    /// Used in place of any of the above when motion is reduced.
    static let reducedFade = Animation.easeInOut(duration: 0.2)

    /// Card drag rotation limit (degrees).
    static let cardMaxRotation: Double = 12
    /// Scale of the card peeking behind the top card.
    static let nextCardScale: CGFloat = 0.94

    /// True when the system Reduce Motion setting or the in-app Gentle Mode is on.
    static var isReduced: Bool {
        UIAccessibility.isReduceMotionEnabled || UserDefaults.standard.bool(forKey: AppSettings.Key.gentleMode)
    }

    /// The animation to use, given the reduce-motion state.
    static func resolve(_ animation: Animation, reduceMotion: Bool = Motion.isReduced) -> Animation {
        reduceMotion ? reducedFade : animation
    }
}

/// `withAnimation` that respects Reduce Motion.
@discardableResult
func withPicnicAnimation<Result>(_ animation: Animation = Motion.snappy, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.resolve(animation), body)
}

private struct ReduceMotionAwareAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        content.animation(Motion.resolve(animation, reduceMotion: systemReduceMotion || gentleMode), value: value)
    }
}

private struct ReduceMotionTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    let transition: AnyTransition

    func body(content: Content) -> some View {
        content.transition((systemReduceMotion || gentleMode) ? .opacity : transition)
    }
}

extension View {
    /// `.animation(_:value:)` that turns into a short fade when motion is reduced.
    func picnicAnimation<V: Equatable>(_ animation: Animation = Motion.snappy, value: V) -> some View {
        modifier(ReduceMotionAwareAnimation(animation: animation, value: value))
    }

    /// `.transition(_:)` that turns into `.opacity` when motion is reduced.
    func picnicTransition(_ transition: AnyTransition) -> some View {
        modifier(ReduceMotionTransition(transition: transition))
    }
}

/// Passes whether motion should be reduced (system setting OR Gentle Mode) to its content.
/// `ReduceMotionReader { reduced in ... }`
struct ReduceMotionReader<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(systemReduceMotion || gentleMode)
    }
}
