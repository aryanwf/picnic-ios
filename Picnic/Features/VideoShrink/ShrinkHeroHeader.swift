import SwiftUI

/// The top of the Shrink tab: how much the library could free at the recommended preset, how much shrinking has
/// saved so far, and a ring of all video storage with the potential saving in lime.
struct ShrinkHeroHeader: View {
    let potentialSavings: Int64
    let videoCount: Int
    let libraryVideoBytes: Int64
    let freedSoFar: Int64
    /// Measured / total while the first measurement runs (nil when done).
    var measuring: (done: Int, total: Int)? = nil

    private var fraction: Double {
        guard libraryVideoBytes > 0 else { return 0 }
        return min(1, max(0, Double(potentialSavings) / Double(libraryVideoBytes)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 0) {
                Text("You could free")
                    .font(PicnicFont.display(30, italic: true, relativeTo: .title2))
                    .foregroundStyle(PicnicColor.textSecondary)
                Text("≈ " + ByteFormatter.string(potentialSavings))
                    .font(PicnicFont.display(64, relativeTo: .largeTitle))
                    .tracking(-0.6)
                    .foregroundStyle(PicnicColor.lime)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .picnicAnimation(Motion.smooth, value: potentialSavings)
                Text(subline)
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.lg) {
                    ring
                    stats
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ring
                    stats
                }
            }

            if let measuring, measuring.total > 0 {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    ProgressView(value: Double(measuring.done), total: Double(max(1, measuring.total)))
                        .tint(PicnicColor.lime)
                    Text("Measuring \(measuring.done) of \(measuring.total) videos")
                        .font(PicnicFont.footnote)
                        .monospacedDigit()
                        .foregroundStyle(PicnicColor.textTertiary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var subline: String {
        switch videoCount {
        case 0: return "Nothing big left to shrink"
        case 1: return "by shrinking 1 video to \(ShrinkPreset.recommended.title)"
        default: return "by shrinking \(videoCount) videos to \(ShrinkPreset.recommended.title)"
        }
    }

    private var ring: some View {
        SavingsRing(fraction: fraction)
            .frame(width: 104, height: 104)
            .overlay {
                VStack(spacing: 0) {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(PicnicFont.display(30, relativeTo: .title2))
                        .monospacedDigit()
                        .foregroundStyle(PicnicColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("of video")
                        .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
                        .textCase(.uppercase)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(Spacing.sm)
            }
    }

    private var stats: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            stat(label: "Video in library", value: ByteFormatter.string(libraryVideoBytes), tint: PicnicColor.textPrimary)
            stat(label: "Freed by shrinking", value: ByteFormatter.string(freedSoFar), tint: PicnicColor.lime)
        }
    }

    private func stat(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(PicnicFont.display(28, relativeTo: .title2))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .picnicLabel()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var accessibilityText: String {
        var parts = ["You could free about \(ByteFormatter.spoken(potentialSavings)) \(subline)."]
        parts.append("That's \(Int((fraction * 100).rounded())) percent of the \(ByteFormatter.spoken(libraryVideoBytes)) of video in your library.")
        parts.append("Freed by shrinking so far: \(ByteFormatter.spoken(freedSoFar)).")
        if let measuring, measuring.total > 0 {
            parts.append("Still measuring, \(measuring.done) of \(measuring.total) videos.")
        }
        return parts.joined(separator: " ")
    }
}

/// A ring of all video storage, with the share shrinking could free in lime. It sweeps in on appear and to each
/// new value, or just appears when motion is reduced.
struct SavingsRing: View {
    /// 0...1
    let fraction: Double
    var lineWidth: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @State private var shown: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(PicnicColor.lavender.opacity(0.28), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, shown)))
                .stroke(PicnicColor.lime, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .onAppear { sweep(to: fraction) }
        .onChange(of: fraction) { _, newValue in sweep(to: newValue) }
        .accessibilityHidden(true)
    }

    private func sweep(to value: Double) {
        if systemReduceMotion || gentleMode {
            shown = value
        } else {
            withAnimation(.spring(response: 1.1, dampingFraction: 0.85)) { shown = value }
        }
    }
}
