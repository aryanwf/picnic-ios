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
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .picnicLabel()
                .lineLimit(1)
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

/// A row of buttons side by side, or stacked when their labels don't fit on one line (narrow screens,
/// large Dynamic Type), so a label is never squeezed into breaking mid-word.
struct AdaptiveButtonRow<Content: View>: View {
    var spacing: CGFloat = Spacing.sm
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) { content }
            VStack(alignment: alignment, spacing: spacing) { content }
        }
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

/// The one byte formatter for media sizes: megabytes with one decimal ("0.8 MB", "412.3 MB"),
/// then gigabytes with two ("1.23 GB"). Decimal units (1 MB = 1,000,000 bytes), like the Photos and Settings apps.
enum ByteFormatter {
    private static let bytesPerMB: Double = 1_000_000

    static func string(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        if value == 0 { return "0 MB" }
        let megabytes = Double(value) / bytesPerMB
        if (megabytes * 10).rounded() / 10 >= 1000 {
            return "\((megabytes / 1000).formatted(.number.precision(.fractionLength(2)))) GB"
        }
        if megabytes < 0.05 { return "< 0.1 MB" }
        return "\(megabytes.formatted(.number.precision(.fractionLength(1)))) MB"
    }

    /// The same value with spelled-out units, for VoiceOver ("4.2 megabytes").
    static func spoken(_ bytes: Int64) -> String {
        let text = string(bytes)
        if text.hasSuffix(" GB") { return text.replacingOccurrences(of: " GB", with: " gigabytes") }
        return text
            .replacingOccurrences(of: "< ", with: "less than ")
            .replacingOccurrences(of: " MB", with: " megabytes")
    }
}

/// A small glass capsule with a media size ("4.2 MB · Live"). Pass `nil` for a shimmering "— MB" placeholder.
struct SizePill: View {
    let text: String?
    var hint: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "internaldrive")
                .imageScale(.small)
            if let text {
                Text(text)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let hint {
                    Text("· \(hint)")
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                Text("— MB")
                    .opacity(pulse ? 0.35 : 0.8)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                            pulse = true
                        }
                    }
            }
        }
        .font(PicnicFont.caption)
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassCapsule()
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: text)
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
