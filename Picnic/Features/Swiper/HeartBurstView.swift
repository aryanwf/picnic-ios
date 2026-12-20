import SwiftUI

/// Double-tap heart: pops 0 → 1.3 → 1.0 with pink particles, then fades. Plays each time `trigger` changes.
/// With reduced motion it only fades in and out.
struct HeartBurstView: View {
    let trigger: Int
    var reduceMotion: Bool = false

    private struct Values {
        var scale: CGFloat = 0
        var opacity: Double = 0
        var spread: CGFloat = 0
    }

    private static let particleAngles: [Double] = (0..<10).map { Double($0) * 36 }

    var body: some View {
        let peak: CGFloat = reduceMotion ? 1 : 1.3
        let start: CGFloat = reduceMotion ? 1 : 0
        let spreadTarget: CGFloat = reduceMotion ? 0 : 1

        ZStack {
            ForEach(Self.particleAngles, id: \.self) { angle in
                Image(systemName: "heart.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(PicnicColor.favorite)
                    .keyframeAnimator(initialValue: Values(), trigger: trigger) { content, value in
                        content
                            .offset(
                                x: CGFloat(cos(angle * .pi / 180)) * 110 * value.spread,
                                y: CGFloat(sin(angle * .pi / 180)) * 110 * value.spread
                            )
                            .scaleEffect(max(0.01, 1 - value.spread * 0.6))
                            .opacity(value.opacity * Double(1 - value.spread * 0.8))
                    } keyframes: { _ in
                        KeyframeTrack(\.spread) {
                            LinearKeyframe(0, duration: 0.05)
                            CubicKeyframe(spreadTarget, duration: 0.6)
                        }
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(1, duration: 0.05)
                            LinearKeyframe(1, duration: 0.35)
                            LinearKeyframe(0, duration: 0.3)
                        }
                    }
            }

            Image(systemName: "heart.fill")
                .font(.system(size: 110))
                .foregroundStyle(PicnicColor.favorite)
                .shadow(color: PicnicColor.favorite.opacity(0.7), radius: 24)
                .keyframeAnimator(initialValue: Values(), trigger: trigger) { content, value in
                    content
                        .scaleEffect(max(0.01, value.scale))
                        .opacity(value.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(start, duration: 0.01)
                        SpringKeyframe(peak, duration: 0.22, spring: .bouncy)
                        SpringKeyframe(1.0, duration: 0.2)
                        LinearKeyframe(1.0, duration: 0.3)
                    }
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(1, duration: 0.12)
                        LinearKeyframe(1, duration: 0.5)
                        LinearKeyframe(0, duration: 0.25)
                    }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
