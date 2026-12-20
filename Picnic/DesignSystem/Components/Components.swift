import SwiftUI

/// Lowercase "picnic" wordmark.
struct Wordmark: View {
    var size: CGFloat = 28
    var color: Color = PicnicColor.textPrimary

    var body: some View {
        Text("picnic")
            .font(PicnicFont.ui(size, weight: .semibold, relativeTo: .title))
            .tracking(-size * 0.02)
            .foregroundStyle(color)
            .accessibilityLabel("Picnic")
    }
}

/// An editorial serif number with a small caps label ("3.2 GB" / "FREED").
struct BigNumberHeader: View {
    let value: String
    let label: String
    var size: CGFloat = 48
    var alignment: HorizontalAlignment = .leading
    var accent: Color = PicnicColor.textPrimary

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(value)
                .font(PicnicFont.display(size))
                .tracking(-size * 0.01)
                .foregroundStyle(accent)
                .contentTransition(.numericText())
                .monospacedDigit()
            Text(label)
                .picnicLabel()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Circular progress ring (lime by default), e.g. "% sorted" for a month.
struct ProgressRing: View {
    /// 0...1
    let progress: Double
    var lineWidth: CGFloat = 4
    var tint: Color = PicnicColor.lime
    var track: Color = PicnicColor.stroke

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .picnicAnimation(Motion.smooth, value: progress)
        .accessibilityLabel("\(Int((progress * 100).rounded())) percent")
    }
}

/// Section title row used on Today / Explore / Me.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(PicnicFont.displaySmall)
                .foregroundStyle(PicnicColor.textPrimary)
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// Placeholder content for features that are not built yet. Feature agents replace it.
struct FeaturePlaceholder: View {
    let title: String
    var systemImage: String = "sparkles"
    var message: String = "Coming soon."

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(PicnicColor.lime)
            Text(title)
                .picnicDisplay(34)
                .multilineTextAlignment(.center)
            Text(message)
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Formats byte counts ("3.2 GB", "412 MB").
enum ByteFormatter {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

#Preview("Components") {
    VStack(spacing: 24) {
        Wordmark()
        BigNumberHeader(value: "3.2 GB", label: "Freed")
        ProgressRing(progress: 0.64).frame(width: 44, height: 44)
        Button("Let's go") {}.buttonStyle(.picnicPrimary)
        Button("Maybe later") {}.buttonStyle(.picnicSecondary)
        HStack {
            Button {} label: { Image(systemName: "xmark") }.buttonStyle(.picnicIcon(tint: PicnicColor.archive))
            Button {} label: { Image(systemName: "checkmark") }.buttonStyle(.picnicIcon(tint: PicnicColor.lime, filled: true))
        }
        GlassCard { Text("Glass card").foregroundStyle(PicnicColor.textPrimary) }
    }
    .padding()
    .picnicBackground()
    .preferredColorScheme(.dark)
}
