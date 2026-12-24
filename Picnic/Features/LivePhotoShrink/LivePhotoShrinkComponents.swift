import SwiftData
import SwiftUI

/// Pushes the full Live Photo list.
struct LivePhotoListRoute: Hashable {
    var mode: LivePhotoShrinkMode = .recommended
}

/// Live Photos picked for a batch, waiting for a mode in `LivePhotoBatchSheet`.
struct LivePhotoBatchRequest: Identifiable {
    let id = UUID()
    let items: [LivePhotoItem]
    var mode: LivePhotoShrinkMode = .recommended
}

/// What a copy can't take along. One calm line, shown wherever a Live Photo is shrunk.
struct LivePhotoCaveatNote: View {
    var body: some View {
        Label {
            Text("Face tags, Loop and Bounce effects and edit history stay with the original.")
        } icon: {
            Image(systemName: "info.circle")
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .font(PicnicFont.footnote)
        .foregroundStyle(PicnicColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The two modes as chips.
struct LivePhotoModeChips: View {
    @Binding var mode: LivePhotoShrinkMode

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(LivePhotoShrinkMode.allCases) { option in
                Button {
                    Haptics.selection()
                    withPicnicAnimation { mode = option }
                } label: {
                    Label(option == .stillOnly ? "Still only" : "Keep motion", systemImage: option.systemImage)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.picnicChip(selected: mode == option))
                .accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Photo mode")
    }
}

/// A selectable mode card with its saving, like the video presets.
struct LivePhotoModeRow: View {
    let mode: LivePhotoShrinkMode
    let isSelected: Bool
    let saving: Int64
    var isEstimate = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? PicnicColor.lime : PicnicColor.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Label(mode.title, systemImage: mode.systemImage)
                        .font(PicnicFont.headline)
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text(mode.detail)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(saving > 0 ? (isEstimate ? "≈ −" : "−") + ByteFormatter.string(saving) : "—")
                    .font(PicnicFont.ui(14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(saving > 0 ? PicnicColor.lime : PicnicColor.textTertiary)
                    .fixedSize()
            }
            .glassCard(cornerRadius: Radius.sm, padding: Spacing.sm)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(isSelected ? PicnicColor.lime.opacity(0.7) : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(mode.title). \(mode.detail). Saves about \(ByteFormatter.spoken(saving)).")
    }
}

/// A Live Photo row: thumbnail, size, date and badges, and the saving of `mode`.
struct LivePhotoRow: View {
    let item: LivePhotoItem
    let mode: LivePhotoShrinkMode
    var state: ShrinkQueue.State? = nil

    var body: some View {
        let saving = item.saving(mode)
        HStack(spacing: Spacing.md) {
            CreativeThumbnail(assetID: item.id, cornerRadius: 10, pointSize: 72)
                .frame(width: 64, height: 64)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "livephoto")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.black.opacity(0.5)))
                        .padding(4)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(ByteFormatter.string(item.bytes))
                    .font(PicnicFont.display(24, relativeTo: .title3))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(item.megapixelsLabel)
                    if let date = item.date {
                        Text("·")
                        Text(date, format: .dateTime.day().month(.abbreviated).year())
                    }
                }
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textSecondary)
                .lineLimit(1)
                badges
            }
            Spacer(minLength: 0)
            if let state, state.isActive || state.isFinished {
                Text(state.text)
                    .font(PicnicFont.caption)
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110, alignment: .trailing)
            } else if saving > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("−" + ByteFormatter.string(saving))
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
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LivePhotoA11y.label(for: item, mode: mode))
        .accessibilityHint("Opens a preview of both modes.")
    }

    @ViewBuilder
    private var badges: some View {
        let labels = badgeLabels
        if !labels.isEmpty {
            HStack(spacing: 4) {
                ForEach(labels, id: \.self) { text in
                    Text(text)
                        .font(PicnicFont.ui(10, weight: .bold, relativeTo: .caption2))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(PicnicColor.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(PicnicColor.surfaceGlass))
                }
            }
        }
    }

    private var badgeLabels: [String] {
        var result: [String] = []
        if item.isEdited { result.append("Edited") }
        if item.isLoopOrBounce { result.append("Loop") }
        if item.needsDownload { result.append("iCloud") }
        return result
    }
}

enum LivePhotoA11y {
    static func label(for item: LivePhotoItem, mode: LivePhotoShrinkMode) -> String {
        var parts = ["Live Photo", ByteFormatter.spoken(item.bytes)]
        if item.isEdited { parts.append("edited") }
        if item.isLoopOrBounce { parts.append("loop or bounce") }
        if item.needsDownload { parts.append("in iCloud") }
        if let date = item.date {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        let saving = item.saving(mode)
        if saving > 0 {
            parts.append("\(mode.title) saves about \(ByteFormatter.spoken(saving))")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Batch sheet

/// One mode for the whole batch, the estimated total, and a free-space check before starting.
struct LivePhotoBatchSheet: View {
    let request: LivePhotoBatchRequest
    var onStart: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var mode: LivePhotoShrinkMode
    @State private var available: Int64?

    init(request: LivePhotoBatchRequest, onStart: @escaping () -> Void = {}) {
        self.request = request
        self.onStart = onStart
        _mode = State(initialValue: request.mode)
    }

    private var items: [LivePhotoItem] { request.items }

    private func saving(for option: LivePhotoShrinkMode) -> Int64 {
        items.reduce(Int64(0)) { $0 + option.estimatedSaving(for: $1) }
    }

    private var cloudCount: Int {
        items.filter(\.needsDownload).count
    }

    /// Copies pile up in Photos as the run goes, so the batch needs room for all of them plus the largest
    /// temporary files at any one time.
    private var neededSpace: Int64 {
        let estimates = items.map { mode.estimatedBytes(for: $0) }
        let temporary = items.map { mode == .stillOnly ? $0.stillBytes : $0.stillBytes + $0.motionBytes }
        return estimates.reduce(Int64(0), +) + (temporary.max() ?? 0) + VideoShrinkService.spaceMargin
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(items.count == 1 ? "Shrink 1 Live Photo" : "Shrink \(items.count) Live Photos")
                            .font(PicnicFont.display(34))
                            .foregroundStyle(PicnicColor.textPrimary)
                        Text("Frees about \(ByteFormatter.string(saving(for: mode)))")
                            .font(PicnicFont.headline)
                            .foregroundStyle(PicnicColor.lime)
                            .contentTransition(.numericText())
                            .picnicAnimation(Motion.smooth, value: mode)
                    }
                    .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("One mode for all of them").picnicLabel()
                        ForEach(LivePhotoShrinkMode.allCases) { option in
                            LivePhotoModeRow(mode: option, isSelected: option == mode, saving: saving(for: option)) {
                                Haptics.selection()
                                withPicnicAnimation { mode = option }
                            }
                        }
                    }

                    notes

                    Button {
                        ShrinkQueue.shared.enqueue(livePhotos: items, mode: mode, context: modelContext)
                        Haptics.impact(.medium)
                        onStart()
                        dismiss()
                    } label: {
                        Label("Start shrinking", systemImage: AppTab.shrinkSymbol)
                    }
                    .buttonStyle(.picnicPrimary)
                    .disabled(items.isEmpty)
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .picnicBackground(animated: false)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                available = VideoShrinkService.availableCapacity()
            }
        }
    }

    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let available, available < neededSpace {
                Label {
                    Text("Only \(ByteFormatter.string(available)) is free and this batch needs about \(ByteFormatter.string(neededSpace)) while it runs. Photos that don't fit are skipped and listed at the end. Empty the Archive or free some space to shrink them all.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(PicnicColor.archive)
                }
            }
            if cloudCount > 0 {
                Label(
                    cloudCount == 1 ? "1 Live Photo is only in iCloud and downloads first." : "\(cloudCount) Live Photos are only in iCloud and download first.",
                    systemImage: "icloud.and.arrow.down"
                )
            }
            ShrinkPreservedNote()
            LivePhotoCaveatNote()
            Label("You decide what happens to the originals at the end.", systemImage: "checkmark.shield")
        }
        .font(PicnicFont.footnote)
        .foregroundStyle(PicnicColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
