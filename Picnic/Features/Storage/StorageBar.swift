import SwiftUI

/// A calm stacked bar of the library by category, in the category colors. Slices under 1% still get a sliver so
/// they're visible. VoiceOver reads it as one element with every category, its size and its share.
struct StorageBar: View {
    let summary: StorageSummary
    var height: CGFloat = 18

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @State private var revealed = false

    private static let gap: CGFloat = 2
    private static let minimumSliver: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            let widths = segmentWidths(total: proxy.size.width)
            HStack(spacing: Self.gap) {
                ForEach(Array(summary.slices.enumerated()), id: \.element.id) { index, slice in
                    Rectangle()
                        .fill(slice.category.color)
                        .frame(width: index < widths.count ? widths[index] : 0)
                }
                Spacer(minLength: 0)
            }
            .frame(width: proxy.size.width, height: height, alignment: .leading)
            .mask(alignment: .leading) {
                Rectangle()
                    .frame(width: revealed ? proxy.size.width : 0)
            }
            .background(PicnicColor.surfaceGlass)
            .clipShape(Capsule(style: .continuous))
        }
        .frame(height: height)
        .onAppear { reveal() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Storage by type")
        .accessibilityValue(accessibilityValue)
    }

    /// Proportional widths, with tiny slices raised to a visible sliver and the rest scaled to fit.
    private func segmentWidths(total: CGFloat) -> [CGFloat] {
        let slices = summary.slices
        guard !slices.isEmpty, summary.totalBytes > 0 else { return [] }
        let available = max(0, total - Self.gap * CGFloat(slices.count - 1))
        let raw = slices.map { CGFloat(summary.fraction(of: $0.bytes)) * available }
        let raised = raw.map { max($0, Self.minimumSliver) }
        let sum = raised.reduce(0, +)
        guard sum > available, sum > 0 else { return raised }
        let extra = sum - available
        let shrinkable = zip(raw, raised).reduce(CGFloat(0)) { $0 + ($1.0 > Self.minimumSliver ? $1.1 : 0) }
        guard shrinkable > 0 else { return raised.map { $0 * available / sum } }
        return raised.map { $0 > Self.minimumSliver ? max(Self.minimumSliver, $0 - extra * $0 / shrinkable) : $0 }
    }

    private func reveal() {
        guard !revealed else { return }
        if systemReduceMotion || gentleMode {
            revealed = true
        } else {
            withAnimation(.easeOut(duration: 0.8)) { revealed = true }
        }
    }

    private var accessibilityValue: String {
        guard !summary.slices.isEmpty else { return "Nothing measured" }
        return summary.slices.map { slice in
            "\(slice.category.title), \(ByteFormatter.spoken(slice.bytes)), \(summary.percentText(of: slice.bytes).replacingOccurrences(of: "< 1%", with: "under 1 percent").replacingOccurrences(of: "%", with: " percent"))"
        }
        .joined(separator: "; ")
    }
}
