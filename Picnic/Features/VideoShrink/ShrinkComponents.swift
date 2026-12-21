import SwiftUI

/// A compact video row: thumbnail with duration, size, resolution and date, and the estimated saving.
/// Pass `isSelected` while multi-selecting to show a check circle instead of the chevron.
struct ShrinkVideoRow: View {
    let item: ShrinkVideoItem
    var isSelected: Bool? = nil

    var body: some View {
        HStack(spacing: Spacing.md) {
            CreativeThumbnail(assetID: item.id, cornerRadius: 10, pointSize: 72)
                .frame(width: 64, height: 64)
                .overlay(alignment: .bottomTrailing) {
                    DurationTag(text: item.durationText)
                        .padding(4)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(ByteFormatter.string(item.bytes))
                    .font(PicnicFont.display(24, relativeTo: .title3))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(item.resolutionLabel)
                    if let date = item.date {
                        Text("·")
                        Text(date, format: .dateTime.day().month(.abbreviated).year())
                    }
                }
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.estimatedSaving > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("−" + ByteFormatter.string(item.estimatedSaving))
                        .font(PicnicFont.ui(15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PicnicColor.lime)
                        .lineLimit(1)
                        .fixedSize()
                    Text("to save")
                        .picnicLabel()
                        .fixedSize()
                }
            }
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? PicnicColor.lime : PicnicColor.textTertiary)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
        .overlay {
            if isSelected == true {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(PicnicColor.lime.opacity(0.7), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ShrinkA11y.label(for: item))
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
        .accessibilityHint(isSelected == nil ? "Opens quality and trim options." : "Toggles selection.")
    }
}

/// "2:31" on a dark capsule, for thumbnails.
struct DurationTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PicnicFont.ui(10, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.black.opacity(0.6)))
    }
}

/// Full-screen empty state for the Shrink tab.
struct ShrinkEmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(PicnicColor.lime)
                .accessibilityHidden(true)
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
        .accessibilityElement(children: .combine)
    }
}

/// Shown when nothing is left that's worth shrinking.
struct ShrinkAllTidyCard: View {
    let hiddenCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("All tidy 🎉")
                .font(PicnicFont.display(34))
                .foregroundStyle(PicnicColor.textPrimary)
            Text(hiddenCount > 0
                 ? "Every video worth shrinking already has a smaller copy. New recordings show up here."
                 : "Your videos are already compact. New recordings show up here.")
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
    }
}

/// VoiceOver phrasing shared by the rows and cards.
enum ShrinkA11y {
    static func label(for item: ShrinkVideoItem) -> String {
        var parts = ["\(item.resolutionLabel) video", spokenDuration(item.duration), ByteFormatter.spoken(item.bytes)]
        if let date = item.date {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if item.estimatedSaving > 0 {
            parts.append("Shrinking saves about \(ByteFormatter.spoken(item.estimatedSaving))")
        }
        return parts.joined(separator: ", ")
    }

    static func spokenDuration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        return formatter.string(from: max(0, seconds.rounded())) ?? ShrinkFormat.duration(seconds)
    }
}
