import SwiftUI

/// A compact video row: thumbnail with duration, size, resolution and date, and the estimated saving.
/// Pass `isSelected` while multi-selecting to show a check circle instead of the chevron.
struct ShrinkVideoRow: View {
    let item: ShrinkVideoItem
    var traits: ShrinkTraits? = nil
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
                ShrinkTraitBadges(item: item, traits: traits, showsResolution: false)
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
        .accessibilityLabel(ShrinkA11y.label(for: item, traits: traits))
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
        .accessibilityHint(isSelected == nil ? "Opens quality and trim options." : "Toggles selection.")
    }
}

/// Small format badges: 4K, 60 fps, HDR, Slo-mo, and a cloud when the video is only in iCloud.
struct ShrinkTraitBadges: View {
    let item: ShrinkVideoItem
    let traits: ShrinkTraits?
    /// Dark capsules for use over a thumbnail; glass otherwise.
    var onImage = false
    /// Off where the resolution is already spelled out next to the badges.
    var showsResolution = true

    private struct Badge: Hashable {
        let text: String
        var systemImage: String? = nil
    }

    private var labels: [Badge] {
        var result: [Badge] = []
        if item.is4K && showsResolution { result.append(Badge(text: "4K")) }
        if item.isSlowMo {
            result.append(Badge(text: "Slo-mo"))
        } else if let traits, traits.isHighFrameRate {
            result.append(Badge(text: "\(Int(traits.frameRate.rounded())) fps"))
        }
        if traits?.isHDR == true { result.append(Badge(text: "HDR")) }
        if traits?.isLocal == false { result.append(Badge(text: "iCloud", systemImage: "icloud")) }
        return result
    }

    var body: some View {
        let labels = labels
        if !labels.isEmpty {
            HStack(spacing: 4) {
                ForEach(labels, id: \.text) { label in
                    HStack(spacing: 3) {
                        if let symbol = label.systemImage {
                            Image(systemName: symbol)
                        }
                        Text(label.text)
                    }
                    .font(PicnicFont.ui(10, weight: .bold, relativeTo: .caption2))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(onImage ? Color.white : PicnicColor.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background {
                        if onImage {
                            Capsule().fill(Color.black.opacity(0.55))
                        } else {
                            Capsule().fill(PicnicColor.surfaceGlass)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(labels.map(\.text).joined(separator: ", ").replacingOccurrences(of: "fps", with: "frames per second"))
        }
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

/// What a shrunk copy takes over from its original (see `VideoShrinkService.saveCopy` and `ShrinkMetadata`).
struct ShrinkPreservedNote: View {
    var body: some View {
        Label {
            Text("Keeps date, location, albums and favorites")
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(PicnicColor.lime)
        }
        .font(PicnicFont.footnote)
        .foregroundStyle(PicnicColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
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

/// A quiet one-line nudge on Today: "Your videos could free ≈ X  Shrink →".
struct ShrinkTeaserCard: View {
    let potentialSavings: Int64
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: AppTab.shrinkSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PicnicColor.lavender)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(PicnicColor.lavender.opacity(0.14)))
                Text("Your videos could free ≈ \(ByteFormatter.string(potentialSavings))")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .monospacedDigit()
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.xs)
                HStack(spacing: 4) {
                    Text("Shrink")
                    Image(systemName: "arrow.right")
                }
                .font(PicnicFont.subheadline.weight(.semibold))
                .foregroundStyle(PicnicColor.lime)
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassBackground(cornerRadius: Radius.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your videos could free about \(ByteFormatter.spoken(potentialSavings))")
        .accessibilityHint("Opens the Shrink tab.")
        .accessibilityAddTraits(.isButton)
    }
}

/// VoiceOver phrasing shared by the rows and cards.
enum ShrinkA11y {
    static func label(for item: ShrinkVideoItem, traits: ShrinkTraits? = nil) -> String {
        var parts = ["\(item.resolutionLabel) video", spokenDuration(item.duration), ByteFormatter.spoken(item.bytes)]
        if item.isSlowMo {
            parts.append("slow motion")
        } else if let traits, traits.isHighFrameRate {
            parts.append("\(Int(traits.frameRate.rounded())) frames per second")
        }
        if traits?.isHDR == true { parts.append("HDR") }
        if traits?.isLocal == false { parts.append("in iCloud") }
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
