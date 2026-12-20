import SwiftUI

/// A one-shot confetti shower in the celebration palette (lime, violet, pink, orchid), drawn with `Canvas`.
/// Hidden entirely when motion is reduced.
struct ConfettiView: View {
    var particleCount: Int = 90
    var duration: TimeInterval = 3.2

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @State private var startDate = Date()
    @State private var particles: [Particle] = []
    @State private var isDone = false

    struct Particle {
        let x: Double
        let delay: Double
        let speed: Double
        let drift: Double
        let spin: Double
        let size: CGSize
        let color: Color
        let isCircle: Bool
    }

    var body: some View {
        if systemReduceMotion || gentleMode {
            Color.clear
        } else {
            TimelineView(.animation(minimumInterval: nil, paused: isDone)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(startDate)
                Canvas { context, size in
                    guard elapsed < duration + 1 else { return }
                    for particle in particles {
                        let t = elapsed - particle.delay
                        guard t > 0 else { continue }
                        let x = particle.x * size.width + particle.drift * sin(t * 3 + particle.spin) * 30
                        let y = -20 + particle.speed * t + 240 * t * t
                        guard y < size.height + 20 else { continue }
                        let fade = max(0, min(1, (duration - t) / 0.8))
                        var copy = context
                        copy.opacity = fade
                        copy.translateBy(x: x, y: y)
                        copy.rotate(by: .radians(particle.spin * t * 4))
                        let rect = CGRect(
                            x: -particle.size.width / 2,
                            y: -particle.size.height / 2,
                            width: particle.size.width,
                            height: particle.size.height
                        )
                        let path = particle.isCircle
                            ? Path(ellipseIn: rect)
                            : Path(roundedRect: rect, cornerRadius: 1.5)
                        copy.fill(path, with: .color(particle.color))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                startDate = Date()
                particles = Self.makeParticles(count: particleCount)
                isDone = false
                DispatchQueue.main.asyncAfter(deadline: .now() + duration + 1) {
                    isDone = true
                }
            }
        }
    }

    private static func makeParticles(count: Int) -> [Particle] {
        let palette = PicnicColor.celebration
        return (0..<count).map { index in
            Particle(
                x: Double.random(in: 0...1),
                delay: Double.random(in: 0...0.6),
                speed: Double.random(in: 60...220),
                drift: Double.random(in: -1...1),
                spin: Double.random(in: -2...2),
                size: CGSize(width: Double.random(in: 6...11), height: Double.random(in: 9...16)),
                color: palette[index % palette.count],
                isCircle: index % 5 == 0
            )
        }
    }
}
