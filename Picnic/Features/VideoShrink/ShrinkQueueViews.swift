import SwiftData
import SwiftUI

/// Videos picked for a batch shrink, waiting for a preset in `ShrinkBatchSheet`.
struct ShrinkBatchRequest: Identifiable {
    let id = UUID()
    let items: [ShrinkVideoItem]
}

// MARK: - Live card

/// Sits at the top of the Shrink tab while a run is going: the current video, its progress, the run's progress
/// and a "freed" counter that ticks up as each video finishes.
struct ShrinkLiveCard: View {
    var onOpen: () -> Void

    private var queue: ShrinkQueue { ShrinkQueue.shared }

    var body: some View {
        let current = queue.currentJob
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button(action: onOpen) {
                HStack(spacing: Spacing.md) {
                    ZStack {
                        if let current {
                            CreativeThumbnail(assetID: current.id, cornerRadius: 12, pointSize: 64)
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PicnicColor.surface)
                        }
                    }
                    .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(queue.isCancelling ? "Stopping…" : "Shrinking \(min(queue.finishedCount + 1, queue.jobs.count)) of \(queue.jobs.count)")
                            .picnicLabel()
                        Text(current?.state.text ?? "Getting ready…")
                            .font(PicnicFont.headline)
                            .foregroundStyle(PicnicColor.textPrimary)
                            .monospacedDigit()
                            .lineLimit(2)
                        ProgressView(value: current?.state.fraction ?? 0)
                            .tint(PicnicColor.lime)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PicnicColor.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every video in this run.")

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    AnimatedBytesLabel(bytes: queue.freedBytes, duration: 0.8)
                        .font(PicnicFont.display(30, relativeTo: .title2))
                        .foregroundStyle(PicnicColor.lime)
                    Text("Freed this run")
                        .picnicLabel()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Freed this run: \(ByteFormatter.spoken(queue.freedBytes))")
                Spacer(minLength: Spacing.sm)
                Button("Cancel", role: .cancel) { queue.cancel() }
                    .buttonStyle(.picnicSecondary(fullWidth: false))
                    .disabled(queue.isCancelling)
            }
            ProgressView(value: queue.overallFraction)
                .tint(PicnicColor.lavender)
                .accessibilityLabel("Overall progress")
            Text("Keep Picnic open until it's done. The screen stays on.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .glassCard()
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(PicnicColor.lime.opacity(0.35), lineWidth: 1)
        }
    }
}

// MARK: - Queue sheet

/// Every video in the current run with its state.
struct ShrinkQueueSheet: View {
    @Environment(\.dismiss) private var dismiss

    private var queue: ShrinkQueue { ShrinkQueue.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    BigNumberHeader(value: ByteFormatter.string(queue.freedBytes), label: "Freed this run", size: 44, accent: PicnicColor.lime)
                    ProgressView(value: queue.overallFraction)
                        .tint(PicnicColor.lime)
                        .accessibilityLabel("Overall progress")
                    LazyVStack(spacing: Spacing.sm) {
                        ForEach(queue.jobs) { job in
                            ShrinkJobRow(job: job)
                        }
                    }
                    if queue.isRunning {
                        Button("Cancel the rest", role: .cancel) { queue.cancel() }
                            .buttonStyle(.picnicSecondary)
                            .disabled(queue.isCancelling)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.bottom, Spacing.xl)
            }
            .picnicBackground(animated: false)
            .navigationTitle(queue.isRunning ? "Shrinking" : "Shrink run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct ShrinkJobRow: View {
    let job: ShrinkQueue.Job

    private var tint: Color {
        switch job.state {
        case .done: return PicnicColor.lime
        case .failed: return PicnicColor.archive
        case .cancelled, .waiting: return PicnicColor.textTertiary
        default: return PicnicColor.textSecondary
        }
    }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            CreativeThumbnail(assetID: job.id, cornerRadius: 10, pointSize: 52)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(job.item.resolutionLabel) · \(job.item.durationText) · \(ByteFormatter.string(job.item.bytes))")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(job.state.text)
                    .font(PicnicFont.footnote)
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
                if job.state.isActive {
                    ProgressView(value: job.state.fraction)
                        .tint(PicnicColor.lime)
                }
            }
            Spacer(minLength: 0)
            stateIcon
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ShrinkA11y.label(for: job.item)). \(job.state.text)")
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch job.state {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(PicnicColor.lime)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PicnicColor.archive)
        case .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(PicnicColor.textTertiary)
        case .waiting:
            Image(systemName: "clock").foregroundStyle(PicnicColor.textTertiary)
        default:
            ProgressView().controlSize(.small).tint(PicnicColor.lime)
        }
    }
}

// MARK: - Batch sheet

/// One preset for the whole batch, the estimated total, and a free-space check before starting.
struct ShrinkBatchSheet: View {
    let request: ShrinkBatchRequest
    var onStart: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var preset: ShrinkPreset = .recommended
    @State private var available: Int64?

    private var items: [ShrinkVideoItem] { request.items }
    private var library: ShrinkLibraryModel { ShrinkLibraryModel.shared }

    private func saving(for option: ShrinkPreset) -> Int64 {
        items.reduce(Int64(0)) { $0 + option.estimatedSaving(for: $1) }
    }

    private var cloudCount: Int {
        items.filter { library.needsDownload($0.id) }.count
    }

    /// Copies pile up in Photos as the run goes, so the batch needs room for all of them, plus the largest
    /// temporary export and the largest iCloud download at any one time.
    private var neededSpace: Int64 {
        let estimates = items.map { preset.estimatedBytes(for: $0, seconds: $0.duration) }
        let downloads = items.filter { library.needsDownload($0.id) }.map(\.bytes)
        return estimates.reduce(Int64(0), +) + (estimates.max() ?? 0) + (downloads.max() ?? 0) + VideoShrinkService.spaceMargin
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(items.count == 1 ? "Shrink 1 video" : "Shrink \(items.count) videos")
                            .font(PicnicFont.display(34))
                            .foregroundStyle(PicnicColor.textPrimary)
                        Text("Frees about \(ByteFormatter.string(saving(for: preset)))")
                            .font(PicnicFont.headline)
                            .foregroundStyle(PicnicColor.lime)
                            .contentTransition(.numericText())
                            .picnicAnimation(Motion.smooth, value: preset)
                    }
                    .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Quality for all of them").picnicLabel()
                        ForEach(ShrinkPreset.allCases) { option in
                            presetRow(option)
                        }
                    }

                    notes

                    Button {
                        ShrinkQueue.shared.enqueue(items, preset: preset, context: modelContext)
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

    private func presetRow(_ option: ShrinkPreset) -> some View {
        let selected = option == preset
        let optionSaving = saving(for: option)
        return Button {
            Haptics.selection()
            withPicnicAnimation { preset = option }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? PicnicColor.lime : PicnicColor.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Spacing.xs) {
                        Text(option.title)
                            .font(PicnicFont.headline)
                            .foregroundStyle(PicnicColor.textPrimary)
                        if option == .recommended {
                            Text("Recommended")
                                .font(PicnicFont.ui(10, weight: .bold, relativeTo: .caption2))
                                .foregroundStyle(PicnicColor.onLime)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(PicnicColor.lime))
                                .fixedSize()
                        }
                    }
                    Text(option.detail)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(optionSaving > 0 ? "−" + ByteFormatter.string(optionSaving) : "—")
                    .font(PicnicFont.ui(14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(optionSaving > 0 ? PicnicColor.lime : PicnicColor.textTertiary)
                    .fixedSize()
            }
            .glassCard(cornerRadius: Radius.sm, padding: Spacing.sm)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(selected ? PicnicColor.lime.opacity(0.7) : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(option.title). \(option.detail). Saves about \(ByteFormatter.spoken(optionSaving)).")
    }

    @ViewBuilder
    private var notes: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let available, available < neededSpace {
                Label {
                    Text("Only \(ByteFormatter.string(available)) is free and this batch needs about \(ByteFormatter.string(neededSpace)) while it runs. Videos that don't fit are skipped and listed at the end. Empty the Archive or free some space to shrink them all.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(PicnicColor.archive)
                }
            }
            if cloudCount > 0 {
                Label(
                    cloudCount == 1 ? "1 video is only in iCloud and downloads first." : "\(cloudCount) videos are only in iCloud and download first.",
                    systemImage: "icloud.and.arrow.down"
                )
            }
            Label("Each copy keeps the video's date, location and favorite. You decide what happens to the originals at the end.", systemImage: "checkmark.shield")
        }
        .font(PicnicFont.footnote)
        .foregroundStyle(PicnicColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Summary sheet

/// The end of a run: what was saved, what failed and why, and one decision for the originals.
struct ShrinkSummarySheet: View {
    let summary: ShrinkQueue.Summary

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var archived = false

    private var count: Int { summary.outcomes.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header
                    if count > 0 {
                        decision
                    }
                    if !summary.failures.isEmpty {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            Text(summary.failures.count == 1 ? "1 couldn't be shrunk" : "\(summary.failures.count) couldn't be shrunk")
                                .picnicLabel()
                            ForEach(summary.failures) { job in
                                ShrinkJobRow(job: job)
                            }
                        }
                    }
                    if summary.cancelledCount > 0 {
                        Text(summary.cancelledCount == 1
                             ? "1 video wasn't shrunk because the run was stopped."
                             : "\(summary.cancelledCount) videos weren't shrunk because the run was stopped.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .picnicBackground(animated: false)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onDisappear {
            // Seen: "Keep both" is the default when the sheet is closed without a decision.
            if ShrinkQueue.shared.summary?.id == summary.id {
                ShrinkQueue.shared.summary = nil
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: count > 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(count > 0 ? PicnicColor.lime : PicnicColor.archive)
                .accessibilityHidden(true)
            if count > 0 {
                Text("Saved \(ByteFormatter.string(summary.savedBytes))")
                    .font(PicnicFont.display(48))
                    .foregroundStyle(PicnicColor.lime)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(count == 1 ? "across 1 video" : "across \(count) videos")
                    .font(PicnicFont.display(26, italic: true, relativeTo: .title2))
                    .foregroundStyle(PicnicColor.textPrimary)
            } else {
                Text("Nothing was shrunk")
                    .font(PicnicFont.display(40))
                    .foregroundStyle(PicnicColor.textPrimary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var decision: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if archived {
                Label {
                    Text(count == 1
                         ? "The original is in the Archive. Empty the Archive to free \(ByteFormatter.string(summary.originalBytes))."
                         : "The \(count) originals are in the Archive. Empty the Archive to free \(ByteFormatter.string(summary.originalBytes)).")
                } icon: {
                    Image(systemName: "archivebox.fill").foregroundStyle(PicnicColor.archive)
                }
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                Button("Done") { dismiss() }
                    .buttonStyle(.picnicSecondary)
            } else {
                Text(count == 1
                     ? "The smaller copy is in your library next to the original (\(ByteFormatter.string(summary.originalBytes)))."
                     : "The smaller copies are in your library next to the \(count) originals (\(ByteFormatter.string(summary.originalBytes))).")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                AdaptiveButtonRow(alignment: .center) {
                    Button("Keep both") {
                        dismiss()
                    }
                    .buttonStyle(.picnicSecondary)

                    Button {
                        ShrinkQueue.shared.archiveOriginals(of: summary, context: modelContext)
                        withPicnicAnimation(Motion.smooth) { archived = true }
                    } label: {
                        Label("Archive originals", systemImage: "archivebox")
                    }
                    .buttonStyle(.picnicPrimary)
                }
                Text("Archiving moves the originals to Picnic's Archive. Nothing is deleted until you empty it.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard()
    }
}
