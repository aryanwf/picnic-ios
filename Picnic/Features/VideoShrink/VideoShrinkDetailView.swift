import AVFoundation
import AVKit
import Observation
import Photos
import SwiftData
import SwiftUI

/// Loads one video for the preview and runs its shrink through `ShrinkPipeline`.
@MainActor
@Observable
final class VideoShrinkModel {
    let item: ShrinkVideoItem
    private(set) var asset: PHAsset?
    private(set) var avAsset: AVAsset?
    private(set) var player: AVPlayer?
    private(set) var isPreparing = true
    /// iCloud download progress while preparing (nil when the video is on the device).
    private(set) var downloadProgress: Double?
    private(set) var isExporting = false
    private(set) var progress: Double = 0
    /// The finished shrink, once the copy is in the library.
    private(set) var outcome: ShrinkOutcome?
    var errorMessage: String?

    /// Size of the saved copy, once it's in the library.
    var savedBytes: Int64? { outcome?.copyBytes }

    @ObservationIgnored private var prepareHandle: ShrinkHandle?
    @ObservationIgnored private var shrinkHandle: ShrinkHandle?

    init(item: ShrinkVideoItem) {
        self.item = item
    }

    func prepare() async {
        guard asset == nil else { return }
        isPreparing = true
        defer {
            isPreparing = false
            downloadProgress = nil
        }
        guard let phAsset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
            errorMessage = ShrinkFailure.missing.errorDescription
            return
        }
        asset = phAsset
        let handle = ShrinkHandle()
        prepareHandle = handle
        let loaded = await VideoShrinkService.loadAVAsset(for: phAsset, handle: handle) { [weak self] value in
            self?.downloadProgress = value
        }
        prepareHandle = nil
        guard let loaded else {
            if !handle.isCancelled {
                errorMessage = ShrinkFailure.loadFailed.errorDescription
            }
            return
        }
        avAsset = loaded
        let player = AVPlayer(playerItem: AVPlayerItem(asset: loaded))
        player.isMuted = true
        self.player = player
    }

    func seek(toFraction fraction: Double) {
        guard let player else { return }
        let time = CMTime(seconds: fraction * item.duration, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Exports, then saves the new copy to Photos. Returns the outcome on success.
    @discardableResult
    func shrink(preset: ShrinkPreset, trim: ClosedRange<Double>?) async -> ShrinkOutcome? {
        guard let avAsset, let asset, !isExporting else { return nil }
        errorMessage = nil
        player?.pause()
        isExporting = true
        progress = 0
        defer { isExporting = false }

        let handle = ShrinkHandle()
        shrinkHandle = handle
        let result = await ShrinkPipeline.shrink(
            item: item,
            preset: preset,
            trim: trim,
            asset: asset,
            avAsset: avAsset,
            handle: handle
        ) { [weak self] phase in
            if case .exporting(let value) = phase {
                self?.progress = value
            }
        }
        shrinkHandle = nil

        switch result {
        case .success(let outcome):
            progress = 1
            self.outcome = outcome
            Haptics.success()
            return outcome
        case .failure(.cancelled):
            return nil
        case .failure(.notSmaller):
            errorMessage = ShrinkFailure.notSmaller.errorDescription
            Haptics.warning()
            return nil
        case .failure(let failure):
            errorMessage = failure.errorDescription
            Haptics.error()
            return nil
        }
    }

    func cancel() {
        prepareHandle?.cancel()
        shrinkHandle?.cancel()
    }
}

/// One video: preview, preset choice, optional trim, estimate, then Shrink.
struct VideoShrinkDetailView: View {
    let item: ShrinkVideoItem
    var onArchived: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var model: VideoShrinkModel
    @State private var preset: ShrinkPreset = .recommended
    @State private var trimEnabled = false
    @State private var lower: Double = 0
    @State private var upper: Double = 1
    @State private var askArchive = false
    @State private var archived = false

    init(item: ShrinkVideoItem, onArchived: @escaping () -> Void = {}) {
        self.item = item
        self.onArchived = onArchived
        _model = State(initialValue: VideoShrinkModel(item: item))
    }

    private var trimRange: ClosedRange<Double>? {
        guard trimEnabled, item.duration > 0 else { return nil }
        let start = lower * item.duration
        let end = max(upper * item.duration, start + 0.1)
        return start...end
    }

    private var outputSeconds: TimeInterval {
        trimRange.map { $0.upperBound - $0.lowerBound } ?? item.duration
    }

    private var estimate: Int64 {
        preset.estimatedBytes(for: item, seconds: outputSeconds)
    }

    private var estimatedSaving: Int64 {
        max(0, item.bytes - estimate)
    }

    /// A batch run is already shrinking (or about to shrink) this video.
    private var isQueued: Bool {
        ShrinkQueue.shared.contains(item.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                playerCard

                HStack(spacing: Spacing.lg) {
                    BigNumberHeader(value: ByteFormatter.string(item.bytes), label: "Now", size: 34)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(PicnicColor.textTertiary)
                    BigNumberHeader(value: "≈ " + ByteFormatter.string(estimate), label: "New copy", size: 34)
                }

                Text(estimatedSaving > 0 ? "Saves about \(ByteFormatter.string(estimatedSaving))" : "This one is already pretty small")
                    .font(PicnicFont.headline)
                    .foregroundStyle(estimatedSaving > 0 ? PicnicColor.lime : PicnicColor.textSecondary)
                    .contentTransition(.numericText())

                presetPicker
                trimSection
                actionSection
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
        .picnicBackground()
        .navigationTitle(item.resolutionLabel + " · " + item.durationText)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.prepare() }
        .onDisappear {
            model.player?.pause()
            model.cancel()
        }
        .confirmationDialog("Archive the original?", isPresented: $askArchive, titleVisibility: .visible) {
            Button("Move original to Archive") { archiveOriginal() }
            Button("Keep both", role: .cancel) {}
        } message: {
            Text("The smaller copy is in your library. Archive the original \(ByteFormatter.string(item.bytes)) video, then empty the Archive to free the space.")
        }
    }

    // MARK: Sections

    private var playerCard: some View {
        let ratio: CGFloat = item.pixelHeight > 0 ? CGFloat(item.pixelWidth) / CGFloat(item.pixelHeight) : 16 / 9
        return ZStack {
            if let player = model.player {
                VideoPlayer(player: player)
            } else {
                CreativeThumbnail(assetID: item.id, cornerRadius: 0, pointSize: 320)
                if let download = model.downloadProgress {
                    VStack(spacing: Spacing.xs) {
                        ProgressView(value: download)
                            .tint(PicnicColor.lime)
                            .frame(maxWidth: 180)
                        Text("Downloading from iCloud… \(Int((download * 100).rounded()))%")
                            .font(PicnicFont.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                    .padding(Spacing.sm)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .accessibilityElement(children: .combine)
                } else if model.isPreparing {
                    ProgressView().tint(PicnicColor.lime)
                }
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 340)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var presetPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Quality").picnicLabel()
            ForEach(ShrinkPreset.allCases) { option in
                let selected = option == preset
                let optionSaving = max(0, item.bytes - option.estimatedBytes(for: item, seconds: outputSeconds))
                Button {
                    Haptics.selection()
                    withPicnicAnimation { preset = option }
                } label: {
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected ? PicnicColor.lime : PicnicColor.textTertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(PicnicFont.headline)
                                .foregroundStyle(PicnicColor.textPrimary)
                            Text(option.detail)
                                .font(PicnicFont.footnote)
                                .foregroundStyle(PicnicColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Text(optionSaving > 0 ? "−" + ByteFormatter.string(optionSaving) : "—")
                            .font(PicnicFont.ui(14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(optionSaving > 0 ? PicnicColor.lime : PicnicColor.textTertiary)
                    }
                    .glassCard(cornerRadius: Radius.sm, padding: Spacing.sm)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(selected ? PicnicColor.lime.opacity(0.7) : Color.clear, lineWidth: 1.5)
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.isExporting)
            }
        }
    }

    private var trimSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Toggle(isOn: $trimEnabled.animation(Motion.resolve(Motion.smooth))) {
                Label("Trim", systemImage: "scissors")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textPrimary)
            }
            .tint(PicnicColor.lime)
            if trimEnabled {
                TrimRangeSlider(lower: $lower, upper: $upper, minimumGap: item.duration > 0 ? min(0.5, 1 / item.duration) : 0.05) { fraction in
                    model.seek(toFraction: fraction)
                }
                HStack {
                    Text(ShrinkFormat.duration(lower * item.duration))
                    Spacer()
                    Text("\(ShrinkFormat.duration(outputSeconds)) kept")
                        .foregroundStyle(PicnicColor.lime)
                    Spacer()
                    Text(ShrinkFormat.duration(upper * item.duration))
                }
                .font(PicnicFont.caption)
                .monospacedDigit()
                .foregroundStyle(PicnicColor.textSecondary)
            }
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.md)
        .disabled(model.isExporting)
    }

    @ViewBuilder
    private var actionSection: some View {
        VStack(spacing: Spacing.sm) {
            if model.isExporting {
                VStack(spacing: Spacing.xs) {
                    ProgressView(value: model.progress)
                        .tint(PicnicColor.lime)
                    Text("Shrinking… \(Int((model.progress * 100).rounded()))%")
                        .font(PicnicFont.footnote)
                        .monospacedDigit()
                        .foregroundStyle(PicnicColor.textSecondary)
                }
                Button("Cancel", role: .cancel) { model.cancel() }
                    .buttonStyle(.picnicSecondary)
            } else if let saved = model.savedBytes {
                VStack(spacing: Spacing.xs) {
                    Label("Saved a \(ByteFormatter.string(saved)) copy to Photos", systemImage: "checkmark.circle.fill")
                        .font(PicnicFont.headline)
                        .foregroundStyle(PicnicColor.lime)
                    if archived {
                        Text("The original is in the Archive. Empty it to free \(ByteFormatter.string(item.bytes)).")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                if !archived {
                    Button {
                        askArchive = true
                    } label: {
                        Label("Archive the original", systemImage: "archivebox")
                    }
                    .buttonStyle(.picnicPrimary)
                } else {
                    Button("Done") { dismiss() }
                        .buttonStyle(.picnicSecondary)
                }
            } else {
                Button {
                    Task {
                        if let outcome = await model.shrink(preset: preset, trim: trimRange) {
                            recordShrink(outcome)
                            askArchive = true
                        }
                    }
                } label: {
                    Label(trimEnabled ? "Trim & shrink" : "Shrink", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.picnicPrimary)
                .disabled(model.avAsset == nil || isQueued)
                ShrinkPreservedNote()
                    .frame(maxWidth: .infinity)
                if isQueued {
                    Text("This video is already in the shrink queue.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }

            if let message = model.errorMessage {
                Text(message)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.archive)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Same bookkeeping as a batch shrink: the copy is kept and linked, the original counts as reviewed (kept unless
    /// the user archives it from the dialog or the button below; "Keep both" changes nothing).
    private func recordShrink(_ outcome: ShrinkOutcome) {
        ShrinkPipeline.record(outcome, context: modelContext)
        ShrinkLibraryModel.shared.markShrunk(item.id)
    }

    private func archiveOriginal() {
        guard let asset = model.asset else { return }
        modelContext.setDecision(.archived, for: asset)
        try? modelContext.save()
        Haptics.success()
        withPicnicAnimation { archived = true }
        onArchived()
    }
}
