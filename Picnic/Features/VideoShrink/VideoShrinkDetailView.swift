import AVFoundation
import AVKit
import Observation
import Photos
import SwiftData
import SwiftUI

/// Loads one video and runs the re-encode.
@MainActor
@Observable
final class VideoShrinkModel {
    let item: ShrinkVideoItem
    private(set) var asset: PHAsset?
    private(set) var avAsset: AVAsset?
    private(set) var player: AVPlayer?
    private(set) var isPreparing = true
    private(set) var isExporting = false
    private(set) var progress: Double = 0
    /// Size of the saved copy, once it's in the library.
    private(set) var savedBytes: Int64?
    /// `localIdentifier` of the saved copy.
    private(set) var savedCopyID: String?
    var errorMessage: String?

    @ObservationIgnored private var session: AVAssetExportSession?

    init(item: ShrinkVideoItem) {
        self.item = item
    }

    func prepare() async {
        guard asset == nil else { return }
        isPreparing = true
        defer { isPreparing = false }
        guard let phAsset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
            errorMessage = "This video is no longer in your library."
            return
        }
        asset = phAsset
        guard let loaded = await VideoShrinkService.loadAVAsset(for: phAsset) else {
            errorMessage = "Couldn't load this video. If it's in iCloud, check your connection."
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

    /// Exports, then saves the new copy to Photos. Returns true on success.
    @discardableResult
    func shrink(preset: ShrinkPreset, trim: ClosedRange<Double>?) async -> Bool {
        guard let avAsset, let asset, !isExporting else { return false }
        errorMessage = nil
        guard let session = AVAssetExportSession(asset: avAsset, presetName: preset.presetName) else {
            errorMessage = "This video can't be converted with that setting."
            return false
        }
        player?.pause()

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(ShrunkCopy.filePrefix + UUID().uuidString)
            .appendingPathExtension("mov")
        session.outputURL = url
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = true
        if let trim {
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: trim.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: trim.upperBound, preferredTimescale: 600)
            )
        }
        self.session = session
        isExporting = true
        progress = 0

        let poll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.progress = Double(session.progress)
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        poll.cancel()
        self.session = nil
        defer {
            isExporting = false
            try? FileManager.default.removeItem(at: url)
        }

        switch session.status {
        case .completed:
            break
        case .cancelled:
            return false
        default:
            errorMessage = session.error?.localizedDescription ?? "The export failed."
            Haptics.error()
            return false
        }

        let bytes = VideoShrinkService.fileSize(at: url)
        if trim == nil && bytes >= item.bytes {
            errorMessage = "The new copy wasn't any smaller, so nothing was saved. Try a lower setting."
            Haptics.warning()
            return false
        }

        do {
            savedCopyID = try await VideoShrinkService.saveCopy(at: url, like: asset)
        } catch {
            errorMessage = "Couldn't save the new copy: \(error.localizedDescription)"
            Haptics.error()
            return false
        }
        progress = 1
        savedBytes = bytes
        Haptics.success()
        return true
    }

    func cancel() {
        session?.cancelExport()
    }
}

/// One video: preview, preset choice, optional trim, estimate, then Shrink.
struct VideoShrinkDetailView: View {
    let item: ShrinkVideoItem
    var onArchived: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var model: VideoShrinkModel
    @State private var preset: ShrinkPreset = .hevc1080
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
                if model.isPreparing {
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
                        if await model.shrink(preset: preset, trim: trimRange) {
                            recordShrink()
                            askArchive = true
                        }
                    }
                } label: {
                    Label(trimEnabled ? "Trim & shrink" : "Shrink", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.picnicPrimary)
                .disabled(model.avAsset == nil)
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

    /// The new copy is kept (shrinking is a "keep this video"), so Explore, decks and the basket count it as sorted.
    /// The original counts as reviewed too.
    private func recordShrink() {
        guard let original = model.asset else { return }
        if let copyID = model.savedCopyID {
            modelContext.recordShrunkCopy(copyID: copyID, of: original, bytes: model.savedBytes ?? 0, originalBytes: item.bytes)
        }
        // Kept unless the user archives it from the dialog or the button below ("Keep both" changes nothing).
        modelContext.markOriginalReviewedAfterShrink(original)
        try? modelContext.save()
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
