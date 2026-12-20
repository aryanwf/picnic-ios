import SwiftUI

/// What the garden shows, derived from progress (spec N9).
/// More sorted photos give a lusher meadow, finished months plant flowers, freed gigabytes grow trees,
/// the streak lights lanterns and achievements bring fireflies.
struct GardenState: Equatable {
    /// 0...1, how green and dense the meadow is.
    var lushness: Double = 0
    var flowers: Int = 0
    var trees: Int = 0
    var lanterns: Int = 0
    var fireflies: Int = 0

    init(lushness: Double = 0, flowers: Int = 0, trees: Int = 0, lanterns: Int = 0, fireflies: Int = 0) {
        self.lushness = lushness
        self.flowers = flowers
        self.trees = trees
        self.lanterns = lanterns
        self.fireflies = fireflies
    }

    init(stats: PicnicStats) {
        let sorted = Double(max(0, stats.sortedCount))
        lushness = min(1, log10(1 + sorted) / log10(5_001))
        flowers = min(64, stats.fullySortedMonths * 3 + stats.sortedCount / 40)
        let gigabytes = Double(stats.bytesFreed) / 1_000_000_000
        trees = min(7, Int(gigabytes.rounded(.down)) + (stats.bytesFreed > 100_000_000 ? 1 : 0))
        lanterns = min(10, stats.currentStreak)
        fireflies = min(12, stats.unlockedAchievements * 2)
    }

    /// A short line describing the garden.
    var caption: String {
        if lushness < 0.05 { return "A bare patch of earth. Sort a few photos to plant the first seeds." }
        if lushness < 0.35 { return "The first shoots are coming up." }
        if lushness < 0.7 { return "Your meadow is filling in nicely." }
        return "A lush, glowing garden of memories."
    }
}

/// The Garden of Memories: a procedural night-time picnic meadow drawn with `Canvas`.
/// Plants grow in when the scene appears and sway gently. It is static when motion is reduced.
struct GardenScene: View {
    let state: GardenState
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @State private var appearedAt = Date()

    private var isStatic: Bool { !animated || systemReduceMotion || gentleMode }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isStatic)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(appearedAt)
            let growth = isStatic ? 1.0 : GardenPainter.easeOut(min(1, max(0, elapsed / 2.2)))
            Canvas { context, size in
                GardenPainter(state: state, time: isStatic ? 0 : elapsed, growth: growth).draw(in: &context, size: size)
            }
        }
        .onAppear { appearedAt = Date() }
        .accessibilityElement()
        .accessibilityLabel("Garden of Memories. \(state.flowers) flowers, \(state.trees) trees, \(state.lanterns) lanterns lit.")
    }
}

/// Draws the garden. Positions come from a fixed-seed generator so the layout stays stable between frames.
struct GardenPainter {
    let state: GardenState
    let time: Double
    /// 0...1 grow-in progress.
    let growth: Double

    static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

    private static let petalColors: [Color] = [
        PicnicColor.pink, PicnicColor.orchid, PicnicColor.limeRaw, PicnicColor.lavender, PicnicColor.offWhite, PicnicColor.coral
    ]

    func draw(in context: inout GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height
        guard w > 0, h > 0 else { return }

        drawSky(in: &context, w: w, h: h)
        drawStars(in: &context, w: w, h: h)
        drawMoon(in: &context, w: w, h: h)
        drawHills(in: &context, w: w, h: h)
        drawTrees(in: &context, w: w, h: h)
        drawLanterns(in: &context, w: w, h: h)
        drawGround(in: &context, w: w, h: h)
        drawBlanket(in: &context, w: w, h: h)
        drawGrass(in: &context, w: w, h: h)
        drawFlowers(in: &context, w: w, h: h)
        drawFireflies(in: &context, w: w, h: h)
    }

    private func groundY(_ x: CGFloat, w: CGFloat, h: CGFloat) -> CGFloat {
        let wave = CGFloat(sin(Double(x / w) * Double.pi * 1.3 + 0.4))
        return h * 0.70 + wave * h * 0.025
    }

    private func sway(_ phase: Double, amount: Double = 1) -> CGFloat {
        CGFloat(sin(time * 1.4 + phase) * amount)
    }

    // MARK: Layers

    private func drawSky(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let rect = Path(CGRect(x: 0, y: 0, width: w, height: h))
        context.fill(rect, with: .linearGradient(
            Gradient(colors: [PicnicColor.aubergine, PicnicColor.aubergineMid, PicnicColor.violet.opacity(0.75)]),
            startPoint: CGPoint(x: w / 2, y: 0),
            endPoint: CGPoint(x: w / 2, y: h * 0.72)
        ))
    }

    private func drawStars(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        var rng = SeededGenerator(seed: 7)
        for i in 0..<36 {
            let x = CGFloat(Double.random(in: 0...1, using: &rng)) * w
            let y = CGFloat(Double.random(in: 0...0.5, using: &rng)) * h
            let r = CGFloat(Double.random(in: 0.6...1.6, using: &rng))
            let twinkle = 0.45 + 0.55 * (0.5 + 0.5 * sin(time * 1.7 + Double(i) * 1.3))
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(Color.white.opacity(twinkle * 0.8)))
        }
    }

    private func drawMoon(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let center = CGPoint(x: w * 0.8, y: h * 0.16)
        let r = min(w, h) * 0.07
        context.fill(Path(ellipseIn: CGRect(x: center.x - r * 3, y: center.y - r * 3, width: r * 6, height: r * 6)),
                     with: .radialGradient(Gradient(colors: [PicnicColor.offWhite.opacity(0.25), .clear]),
                                           center: center, startRadius: r * 0.5, endRadius: r * 3))
        context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                     with: .color(PicnicColor.offWhite))
        // Crescent shadow.
        context.fill(Path(ellipseIn: CGRect(x: center.x - r * 0.55, y: center.y - r * 1.05, width: r * 2, height: r * 2)),
                     with: .color(PicnicColor.aubergineMid.opacity(0.85)))
    }

    private func drawHills(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        var back = Path()
        back.move(to: CGPoint(x: 0, y: h * 0.62))
        back.addQuadCurve(to: CGPoint(x: w * 0.55, y: h * 0.58), control: CGPoint(x: w * 0.25, y: h * 0.46))
        back.addQuadCurve(to: CGPoint(x: w, y: h * 0.6), control: CGPoint(x: w * 0.8, y: h * 0.5))
        back.addLine(to: CGPoint(x: w, y: h))
        back.addLine(to: CGPoint(x: 0, y: h))
        back.closeSubpath()
        context.fill(back, with: .color(Color(hex: 0x1C1433)))
        context.fill(back, with: .color(Color(hex: 0x1D4A3A).opacity(state.lushness * 0.9)))
    }

    private func drawGround(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        var ground = Path()
        ground.move(to: CGPoint(x: 0, y: groundY(0, w: w, h: h)))
        let steps = 24
        for step in 1...steps {
            let x = w * CGFloat(step) / CGFloat(steps)
            ground.addLine(to: CGPoint(x: x, y: groundY(x, w: w, h: h)))
        }
        ground.addLine(to: CGPoint(x: w, y: h))
        ground.addLine(to: CGPoint(x: 0, y: h))
        ground.closeSubpath()
        let dull = Color(hex: 0x241B35)
        let green = Color(hex: 0x2E7D4F)
        context.fill(ground, with: .color(dull))
        context.fill(ground, with: .linearGradient(
            Gradient(colors: [green.opacity(0.35 + state.lushness * 0.65), Color(hex: 0x123524).opacity(state.lushness)]),
            startPoint: CGPoint(x: 0, y: h * 0.68),
            endPoint: CGPoint(x: 0, y: h)
        ))
    }

    private func drawTrees(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        guard state.trees > 0 else { return }
        var rng = SeededGenerator(seed: 11)
        let slots: [CGFloat] = [0.12, 0.88, 0.3, 0.68, 0.05, 0.5, 0.95]
        for i in 0..<min(state.trees, slots.count) {
            let local = max(0, min(1, growth * 1.5 - Double(i) * 0.08))
            guard local > 0 else { continue }
            let x = w * slots[i] + CGFloat(Double.random(in: -8...8, using: &rng))
            let baseY = h * 0.62 + CGFloat(Double.random(in: -6...6, using: &rng))
            let height = h * CGFloat(0.16 + Double.random(in: 0...0.06, using: &rng)) * CGFloat(local)
            let trunkWidth = max(3, w * 0.012)
            let top = CGPoint(x: x + sway(Double(i), amount: 1.5), y: baseY - height)

            var trunk = Path()
            trunk.move(to: CGPoint(x: x, y: baseY))
            trunk.addLine(to: top)
            context.stroke(trunk, with: .color(Color(hex: 0x3A2A28)), style: StrokeStyle(lineWidth: trunkWidth, lineCap: .round))

            let canopy = height * 0.42
            let blobs: [(CGFloat, CGFloat, CGFloat)] = [(0, -0.2, 1), (-0.55, 0.15, 0.75), (0.55, 0.1, 0.8), (0, 0.35, 0.7)]
            for (index, blob) in blobs.enumerated() {
                let r = canopy * blob.2
                let cx = top.x + canopy * blob.0 + sway(Double(i) + Double(index), amount: 1)
                let cy = top.y + canopy * blob.1
                let shade = index == 0 ? Color(hex: 0x3FA866) : Color(hex: 0x2F8A55)
                context.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                             with: .color(shade.opacity(0.92)))
            }
        }
    }

    private func drawLanterns(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        guard state.lanterns > 0 else { return }
        let start = CGPoint(x: w * 0.06, y: h * 0.3)
        let end = CGPoint(x: w * 0.94, y: h * 0.27)
        let control = CGPoint(x: w * 0.5, y: h * 0.42)
        var string = Path()
        string.move(to: start)
        string.addQuadCurve(to: end, control: control)
        context.stroke(string, with: .color(Color.white.opacity(0.25)), lineWidth: 1)

        let count = state.lanterns
        for i in 0..<count {
            let t = (Double(i) + 1) / (Double(count) + 1)
            let point = quadPoint(start, control, end, t: t)
            let lit = max(0, min(1, growth * 2 - t))
            let flicker = 0.85 + 0.15 * sin(time * 3.1 + Double(i) * 2.2)
            let r: CGFloat = max(5, w * 0.018)
            let center = CGPoint(x: point.x + sway(Double(i) * 0.7, amount: 1.2), y: point.y + r * 1.4)
            context.fill(Path(ellipseIn: CGRect(x: center.x - r * 4, y: center.y - r * 4, width: r * 8, height: r * 8)),
                         with: .radialGradient(Gradient(colors: [PicnicColor.limeRaw.opacity(0.45 * lit * flicker), .clear]),
                                               center: center, startRadius: 0, endRadius: r * 4))
            var cord = Path()
            cord.move(to: point)
            cord.addLine(to: CGPoint(x: center.x, y: center.y - r))
            context.stroke(cord, with: .color(Color.white.opacity(0.3)), lineWidth: 0.8)
            let body = Path(roundedRect: CGRect(x: center.x - r * 0.75, y: center.y - r, width: r * 1.5, height: r * 2),
                            cornerRadius: r * 0.6)
            context.fill(body, with: .color(i % 2 == 0 ? PicnicColor.limeRaw.opacity(0.4 + 0.6 * lit) : PicnicColor.orchid.opacity(0.4 + 0.6 * lit)))
        }
    }

    private func drawBlanket(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let cx = w * 0.5
        let cy = h * 0.82
        let bw = w * 0.34
        let bh = h * 0.09
        let skew = bw * 0.18
        let corners = [
            CGPoint(x: cx - bw / 2 + skew, y: cy - bh / 2),
            CGPoint(x: cx + bw / 2 + skew, y: cy - bh / 2),
            CGPoint(x: cx + bw / 2 - skew, y: cy + bh / 2),
            CGPoint(x: cx - bw / 2 - skew, y: cy + bh / 2)
        ]
        var blanket = Path()
        blanket.addLines(corners)
        blanket.closeSubpath()
        context.fill(blanket, with: .color(PicnicColor.coral.opacity(0.9)))

        // Gingham stripes.
        context.drawLayer { layer in
            layer.clip(to: blanket)
            let stripes = 6
            for i in 0...stripes {
                let t = CGFloat(i) / CGFloat(stripes)
                var vertical = Path()
                vertical.move(to: interpolate(corners[0], corners[1], t))
                vertical.addLine(to: interpolate(corners[3], corners[2], t))
                layer.stroke(vertical, with: .color(PicnicColor.offWhite.opacity(0.5)), lineWidth: bw / CGFloat(stripes * 3))
                var horizontal = Path()
                horizontal.move(to: interpolate(corners[0], corners[3], t))
                horizontal.addLine(to: interpolate(corners[1], corners[2], t))
                layer.stroke(horizontal, with: .color(PicnicColor.offWhite.opacity(0.5)), lineWidth: bh / CGFloat(stripes * 2))
            }
        }

        // A little basket on the blanket.
        let basket = CGRect(x: cx + bw * 0.08, y: cy - bh * 0.9, width: bw * 0.22, height: bh * 0.7)
        context.fill(Path(roundedRect: basket, cornerRadius: 4), with: .color(Color(hex: 0xC48A4A)))
        var handle = Path()
        handle.addArc(center: CGPoint(x: basket.midX, y: basket.minY), radius: basket.width * 0.4,
                      startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        context.stroke(handle, with: .color(Color(hex: 0x8C5A2B)), lineWidth: 2.5)
    }

    private func drawGrass(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        var rng = SeededGenerator(seed: 23)
        let count = Int(24 + state.lushness * 150)
        let green = Color(hex: 0x5BD17E)
        let dry = Color(hex: 0x6B5E7A)
        for i in 0..<count {
            let x = CGFloat(Double.random(in: 0...1, using: &rng)) * w
            let depth = CGFloat(Double.random(in: 0...1, using: &rng))
            let base = CGPoint(x: x, y: groundY(x, w: w, h: h) + depth * h * 0.27)
            let heightScale = 0.4 + state.lushness * 0.9
            let length = CGFloat(Double.random(in: 6...16, using: &rng) * heightScale) * (0.6 + depth * 0.6) * CGFloat(growth)
            guard length > 0.5 else { continue }
            let tip = CGPoint(x: base.x + sway(Double(i) * 0.37 + Double(x) * 0.01, amount: 2.5) + CGFloat(Double.random(in: -3...3, using: &rng)),
                              y: base.y - length)
            var blade = Path()
            blade.move(to: base)
            blade.addQuadCurve(to: tip, control: CGPoint(x: base.x, y: base.y - length * 0.6))
            let color = i % 3 == 0 ? dry : green
            context.stroke(blade, with: .color(color.opacity(0.45 + state.lushness * 0.5)),
                           style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
    }

    private func drawFlowers(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        guard state.flowers > 0 else { return }
        var rng = SeededGenerator(seed: 42)
        let count = state.flowers
        for i in 0..<count {
            var x = CGFloat(Double.random(in: 0.03...0.97, using: &rng)) * w
            let depth = CGFloat(Double.random(in: 0...1, using: &rng))
            // Keep the blanket clear.
            if abs(x - w * 0.5) < w * 0.2 && depth > 0.25 && depth < 0.7 {
                x = x < w * 0.5 ? x - w * 0.2 : x + w * 0.2
            }
            let base = CGPoint(x: x, y: groundY(x, w: w, h: h) + depth * h * 0.25)
            let local = max(0, min(1, growth * 1.6 - Double(i) / Double(max(1, count)) * 0.6))
            guard local > 0.01 else { continue }
            let stemLength = CGFloat(Double.random(in: 12...26, using: &rng)) * (0.7 + depth * 0.5) * CGFloat(local)
            let head = CGPoint(x: base.x + sway(Double(i) * 0.9, amount: 2), y: base.y - stemLength)

            var stem = Path()
            stem.move(to: base)
            stem.addQuadCurve(to: head, control: CGPoint(x: base.x - 3, y: base.y - stemLength * 0.5))
            context.stroke(stem, with: .color(Color(hex: 0x3FA866)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

            let colorIndex = Int.random(in: 0..<Self.petalColors.count, using: &rng)
            let petal = Self.petalColors[colorIndex]
            let petalRadius = CGFloat(Double.random(in: 2.6...4.6, using: &rng)) * (0.7 + depth * 0.5) * CGFloat(local)
            let petals = 5
            let spin = time * 0.2 + Double(i)
            for p in 0..<petals {
                let angle = Double(p) / Double(petals) * 2 * .pi + spin
                let px = head.x + CGFloat(cos(angle)) * petalRadius * 1.1
                let py = head.y + CGFloat(sin(angle)) * petalRadius * 1.1
                context.fill(Path(ellipseIn: CGRect(x: px - petalRadius, y: py - petalRadius, width: petalRadius * 2, height: petalRadius * 2)),
                             with: .color(petal.opacity(0.95)))
            }
            let core = petalRadius * 0.8
            context.fill(Path(ellipseIn: CGRect(x: head.x - core, y: head.y - core, width: core * 2, height: core * 2)),
                         with: .color(Color(hex: 0xFFD84D)))
        }
    }

    private func drawFireflies(in context: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        guard state.fireflies > 0 else { return }
        var rng = SeededGenerator(seed: 99)
        for i in 0..<state.fireflies {
            let ax = Double.random(in: 0.1...0.9, using: &rng)
            let ay = Double.random(in: 0.45...0.8, using: &rng)
            let speed = Double.random(in: 0.2...0.5, using: &rng)
            let x = CGFloat(ax + 0.05 * sin(time * speed + Double(i))) * w
            let y = CGFloat(ay + 0.03 * cos(time * speed * 1.3 + Double(i) * 2)) * h
            let glow = 0.4 + 0.6 * (0.5 + 0.5 * sin(time * 2.4 + Double(i) * 1.7))
            let r: CGFloat = 10
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(Gradient(colors: [PicnicColor.limeRaw.opacity(0.7 * glow * growth), .clear]),
                                               center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
        }
    }

    // MARK: Geometry helpers

    private func quadPoint(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, t: Double) -> CGPoint {
        let s = CGFloat(t)
        let u = 1 - s
        return CGPoint(
            x: u * u * p0.x + 2 * u * s * p1.x + s * s * p2.x,
            y: u * u * p0.y + 2 * u * s * p1.y + s * s * p2.y
        )
    }

    private func interpolate(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}
