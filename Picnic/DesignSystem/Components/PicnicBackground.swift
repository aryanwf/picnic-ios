import SwiftUI

/// The "Midnight Picnic" backdrop: near-black with slowly drifting violet / aubergine glows.
/// Pass `tint` (for example the dominant color of the current photo) to color the main glow.
/// Uses `MeshGradient` on iOS 18+ and radial-gradient blobs on iOS 17. It is static when motion is reduced.
struct PicnicBackground: View {
    var tint: Color? = nil
    var intensity: Double = 1
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @Environment(\.colorScheme) private var colorScheme

    private var isStatic: Bool { !animated || systemReduceMotion || gentleMode }

    var body: some View {
        ZStack {
            PicnicColor.bg
            if isStatic {
                glows(time: 0)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    glows(time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glows(time: TimeInterval) -> some View {
        let strength = (colorScheme == .dark ? 1.0 : 0.35) * intensity
        if #available(iOS 18.0, *) {
            MeshGlow(time: time, tint: tint ?? PicnicColor.glowViolet)
                .opacity(0.55 * strength)
                .blur(radius: 40)
        } else {
            BlobGlow(time: time, tint: tint ?? PicnicColor.glowViolet)
                .opacity(strength)
        }
    }
}

@available(iOS 18.0, *)
private struct MeshGlow: View {
    let time: TimeInterval
    let tint: Color

    var body: some View {
        let t = Float(time)
        let d1 = 0.12 * sin(t * 0.21)
        let d2 = 0.10 * cos(t * 0.17)
        let d3 = 0.08 * sin(t * 0.13 + 1.3)
        let points: [SIMD2<Float>] = [
            SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
            SIMD2(0, 0.5), SIMD2(0.5 + d1, 0.45 + d2), SIMD2(1, 0.5 + d3),
            SIMD2(0, 1), SIMD2(0.5 + d3, 1), SIMD2(1, 1)
        ]
        let colors: [Color] = [
            PicnicColor.bg, PicnicColor.aubergineMid, PicnicColor.bg,
            PicnicColor.aubergine, tint, PicnicColor.aubergineMid,
            PicnicColor.bg, PicnicColor.aubergine, PicnicColor.bg
        ]
        MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }
}

private struct BlobGlow: View {
    let time: TimeInterval
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let t = time
            ZStack {
                blob(color: tint, radius: size.width * 0.9)
                    .offset(x: size.width * (-0.25 + 0.08 * sin(t * 0.21)),
                            y: size.height * (-0.22 + 0.05 * cos(t * 0.17)))
                    .opacity(0.55)
                blob(color: PicnicColor.aubergineMid, radius: size.width * 1.1)
                    .offset(x: size.width * (0.3 + 0.06 * cos(t * 0.15)),
                            y: size.height * (0.25 + 0.06 * sin(t * 0.19)))
                    .opacity(0.8)
                blob(color: PicnicColor.orchid, radius: size.width * 0.6)
                    .offset(x: size.width * (0.35 + 0.05 * sin(t * 0.11)),
                            y: size.height * (-0.35 + 0.04 * cos(t * 0.23)))
                    .opacity(0.18)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func blob(color: Color, radius: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: radius / 2))
            .frame(width: radius, height: radius)
    }
}

extension View {
    /// Places the Midnight Picnic backdrop behind the view.
    func picnicBackground(tint: Color? = nil, animated: Bool = true) -> some View {
        background { PicnicBackground(tint: tint, animated: animated) }
    }
}
