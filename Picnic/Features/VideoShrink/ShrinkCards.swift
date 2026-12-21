import SwiftUI

/// A large "biggest win" card: thumbnail with format badges and duration, current size → estimated size, the
/// saving, and a one-tap Shrink at the recommended preset. Tapping the picture opens the detail screen.
struct ShrinkWinCard: View {
    let item: ShrinkVideoItem
    let traits: ShrinkTraits?
    /// The video's state in the queue (nil when it isn't in the current or last run).
    let state: ShrinkQueue.State?
    var onShrink: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            NavigationLink(value: item) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    CreativeThumbnail(assetID: item.id, cornerRadius: Radius.md, pointSize: 360)
                        .frame(height: 180)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .topLeading) {
                            ShrinkTraitBadges(item: item, traits: traits, onImage: true)
                                .padding(Spacing.xs)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            DurationTag(text: item.durationText)
                                .padding(Spacing.xs)
                        }
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text(ByteFormatter.string(item.bytes))
                            .foregroundStyle(PicnicColor.textPrimary)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PicnicColor.textTertiary)
                        Text("≈ " + ByteFormatter.string(item.estimatedBytes))
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                    .font(PicnicFont.display(28, relativeTo: .title2))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    Text("Saves ≈ \(ByteFormatter.string(item.estimatedSaving))")
                        .font(PicnicFont.headline)
                        .foregroundStyle(PicnicColor.lime)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ShrinkA11y.label(for: item, traits: traits))
            .accessibilityHint("Opens quality and trim options.")
            .accessibilityAddTraits(.isButton)

            action
        }
        .glassCard(padding: Spacing.sm)
    }

    @ViewBuilder
    private var action: some View {
        switch state {
        case .some(.waiting):
            Label("Queued", systemImage: "clock")
                .font(PicnicFont.button)
                .foregroundStyle(PicnicColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassCapsule()
                .accessibilityLabel("Queued to shrink")
        case .some(.done(let saved)):
            Label("Saved \(ByteFormatter.string(saved))", systemImage: "checkmark.circle.fill")
                .font(PicnicFont.button)
                .foregroundStyle(PicnicColor.lime)
                .frame(maxWidth: .infinity, minHeight: 52)
        case .some(let active) where active.isActive:
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ProgressView(value: active.fraction)
                    .tint(PicnicColor.lime)
                Text(active.text)
                    .font(PicnicFont.footnote)
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(minHeight: 52)
            .accessibilityElement(children: .combine)
        default:
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Button(action: onShrink) {
                    Label("Shrink", systemImage: AppTab.shrinkSymbol)
                }
                .buttonStyle(.picnicPrimary)
                .accessibilityLabel("Shrink, saves about \(ByteFormatter.spoken(item.estimatedSaving))")
                if case .some(.failed(let message)) = state {
                    Text(message)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.archive)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A small card for "Recently recorded": thumbnail, how long ago, and the saving. Opens the detail screen.
struct ShrinkCompactCard: View {
    let item: ShrinkVideoItem
    let traits: ShrinkTraits?

    var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                CreativeThumbnail(assetID: item.id, cornerRadius: Radius.sm, pointSize: 160)
                    .frame(width: 150, height: 112)
                    .overlay(alignment: .bottomTrailing) {
                        DurationTag(text: item.durationText)
                            .padding(4)
                    }
                    .overlay(alignment: .topLeading) {
                        ShrinkTraitBadges(item: item, traits: traits, onImage: true)
                            .padding(4)
                    }
                Text("−" + ByteFormatter.string(item.estimatedSaving))
                    .font(PicnicFont.ui(15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.lime)
                    .lineLimit(1)
                if let date = item.date {
                    Text(date, format: .relative(presentation: .named))
                        .font(PicnicFont.caption)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 150, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ShrinkA11y.label(for: item, traits: traits))
        .accessibilityHint("Opens quality and trim options.")
        .accessibilityAddTraits(.isButton)
    }
}
