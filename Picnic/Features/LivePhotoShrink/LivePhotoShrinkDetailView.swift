import ImageIO
import Observation
import Photos
import SwiftData
import SwiftUI
import UIKit

/// Builds a preview copy for one Live Photo in either mode, then saves the one the user picks.
@MainActor
@Observable
final class LivePhotoShrinkModel {
    let item: LivePhotoItem
    /// Built copies by mode, kept until saved or the screen closes.
    private(set) var results: [LivePhotoShrinkMode: LivePhotoShrinkResult] = [:]
    private(set) var phase: ShrinkPhase?
    private(set) var isSaving = false
    private(set) var outcome: ShrinkOutcome?
    private(set) var beforeImage: UIImage?
    private(set) var afterImages: [LivePhotoShrinkMode: UIImage] = [:]
    var errorMessage: String?

    @ObservationIgnored private var handle: ShrinkHandle?

    init(item: LivePhotoItem) {
        self.item = item
    }

    var isBusy: Bool { phase != nil }

    /// Builds the copy for `mode` (downloading from iCloud if needed) and loads the before/after stills.
    func preview(_ mode: LivePhotoShrinkMode) async {
        guard results[mode] == nil, !isBusy, outcome == nil else { return }
        errorMessage = nil
        let handle = ShrinkHandle()
        self.handle = handle
        phase = .preparing
        let built = await LivePhotoShrinkPipeline.build(item: item, mode: mode, handle: handle) { [weak self] value in
            self?.phase = value
        }
        self.handle = nil
        phase = nil
        switch built {
        case .success(let result):
            results[mode] = result
            Haptics.selection()
            await loadImages(for: result)
        case .failure(.cancelled):
            break
        case .failure(let failure):
            errorMessage = failure.errorDescription
            Haptics.warning()
        }
    }

    /// Saves the previewed copy for `mode`. Returns the outcome on success.
    func save(_ mode: LivePhotoShrinkMode) async -> ShrinkOutcome? {
        guard let result = results[mode], !isSaving, outcome == nil else { return nil }
        errorMessage = nil
        isSaving = true
        defer { isSaving = false }
        let handle = ShrinkHandle()
        self.handle = handle
        let saved = await LivePhotoShrinkPipeline.save(result, handle: handle) { _ in }
        self.handle = nil
        switch saved {
        case .success(let outcome):
            self.outcome = outcome
            discardAll()
            Haptics.success()
            return outcome
        case .failure(.cancelled):
            return nil
        case .failure(let failure):
            errorMessage = failure.errorDescription
            Haptics.error()
            return nil
        }
    }

    func cancel() {
        handle?.cancel()
    }

    func discardAll() {
        for result in results.values {
            result.discard()
        }
        results = [:]
    }

    private func loadImages(for result: LivePhotoShrinkResult) async {
        let source = result.sourceStillURL
        let still = result.stillURL
        let needsBefore = beforeImage == nil
        let images = await Task.detached(priority: .userInitiated) {
            ImagePair(
                before: needsBefore ? LivePhotoPreviewImage.load(source) : nil,
                after: LivePhotoPreviewImage.load(still)
            )
        }.value
        if let before = images.before { beforeImage = before }
        if let after = images.after { afterImages[result.mode] = after }
    }
}

private struct ImagePair: @unchecked Sendable {
    let before: UIImage?
    let after: UIImage?
}

/// Decodes a preview-sized, upright image straight from a file (never the full 48 MP bitmap).
enum LivePhotoPreviewImage {
    static let maxPixels = 2400

    static func load(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// One Live Photo: both modes with their savings, a preview copy built before anything is saved (exact sizes,
/// and for Keep motion a zoomable before/after of the still), then Save.
struct LivePhotoShrinkDetailView: View {
    let item: LivePhotoItem

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var model: LivePhotoShrinkModel
    @State private var mode: LivePhotoShrinkMode
    @State private var askArchive = false
    @State private var archived = false

    init(item: LivePhotoItem, mode: LivePhotoShrinkMode = .recommended) {
        self.item = item
        _model = State(initialValue: LivePhotoShrinkModel(item: item))
        _mode = State(initialValue: mode)
    }

    private var result: LivePhotoShrinkResult? { model.results[mode] }

    private var isQueued: Bool { ShrinkQueue.shared.contains(item.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                previewCard
                sizes
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Mode").picnicLabel()
                    ForEach(LivePhotoShrinkMode.allCases) { option in
                        let built = model.results[option]
                        LivePhotoModeRow(
                            mode: option,
                            isSelected: option == mode,
                            saving: built?.savedBytes ?? option.estimatedSaving(for: item),
                            isEstimate: built == nil
                        ) {
                            Haptics.selection()
                            withPicnicAnimation { mode = option }
                        }
                        .disabled(model.isBusy || model.isSaving || model.outcome != nil)
                    }
                }
                actions
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
        .picnicBackground()
        .navigationTitle("Live Photo")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            model.cancel()
            model.discardAll()
        }
        .confirmationDialog("Archive the original?", isPresented: $askArchive, titleVisibility: .visible) {
            Button("Move original to Archive") { archiveOriginal() }
            Button("Keep both", role: .cancel) {}
        } message: {
            Text("The smaller copy is in your library. Archive the original \(ByteFormatter.string(item.bytes)) Live Photo, then empty the Archive to free the space.")
        }
    }

    // MARK: Preview

    @ViewBuilder
    private var previewCard: some View {
        let ratio: CGFloat = item.pixelHeight > 0 ? CGFloat(item.pixelWidth) / CGFloat(item.pixelHeight) : 4 / 3
        if mode == .keepMotion, let before = model.beforeImage, let after = model.afterImages[.keepMotion] {
            LivePhotoCompareView(before: before, after: after, aspectRatio: ratio)
        } else {
            ZStack {
                CreativeThumbnail(assetID: item.id, cornerRadius: 0, pointSize: 360)
                if let phase = model.phase {
                    progressOverlay(phase)
                }
            }
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if mode == .stillOnly && model.phase == nil {
                    Text("The photo is kept exactly as it is")
                        .font(PicnicFont.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .padding(Spacing.sm)
                }
            }
        }
    }

    private func progressOverlay(_ phase: ShrinkPhase) -> some View {
        let text: String
        let value: Double?
        switch phase {
        case .preparing:
            text = "Getting ready…"
            value = nil
        case .downloading(let progress):
            text = "Downloading from iCloud… \(Int((progress * 100).rounded()))%"
            value = progress
        case .exporting(let progress):
            text = "Compressing… \(Int((progress * 100).rounded()))%"
            value = progress
        case .saving:
            text = "Saving to Photos…"
            value = nil
        }
        return VStack(spacing: Spacing.xs) {
            if let value {
                ProgressView(value: min(1, max(0, value)))
                    .tint(PicnicColor.lime)
                    .frame(maxWidth: 180)
            } else {
                ProgressView().tint(PicnicColor.lime)
            }
            Text(text)
                .font(PicnicFont.footnote)
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(Spacing.sm)
        .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Color.black.opacity(0.6)))
        .accessibilityElement(children: .combine)
    }

    // MARK: Sizes

    private var sizes: some View {
        let copyBytes = result?.copyBytes ?? mode.estimatedBytes(for: item)
        let saving = max(0, item.bytes - copyBytes)
        let exact = result != nil
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.lg) {
                BigNumberHeader(value: ByteFormatter.string(item.bytes), label: "Original", size: 34)
                Image(systemName: "arrow.right")
                    .foregroundStyle(PicnicColor.textTertiary)
                    .accessibilityHidden(true)
                BigNumberHeader(value: (exact ? "" : "≈ ") + ByteFormatter.string(copyBytes), label: exact ? "New copy" : "New copy, estimated", size: 34)
            }
            Text(saving > 0 ? "Saves \(exact ? "" : "about ")\(ByteFormatter.string(saving))" : "This one is already pretty small")
                .font(PicnicFont.headline)
                .foregroundStyle(saving > 0 ? PicnicColor.lime : PicnicColor.textSecondary)
                .contentTransition(.numericText())
            if let result {
                breakdown(result)
            }
        }
    }

    private func breakdown(_ result: LivePhotoShrinkResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch result.mode {
            case .stillOnly:
                Text("Photo \(ByteFormatter.string(result.stillBytes)), unchanged · Motion \(ByteFormatter.string(item.motionBytes)) dropped")
            case .keepMotion:
                Text("Photo \(ByteFormatter.string(item.stillBytes)) → \(ByteFormatter.string(result.stillBytes))")
                Text("Motion \(ByteFormatter.string(item.motionBytes)) → \(ByteFormatter.string(result.movieBytes))")
            }
            if item.isEdited {
                Text("Edited: the copy starts from your edited version.")
            }
        }
        .font(PicnicFont.footnote)
        .monospacedDigit()
        .foregroundStyle(PicnicColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            if let outcome = model.outcome {
                VStack(spacing: Spacing.xs) {
                    Label("Saved a \(ByteFormatter.string(outcome.copyBytes)) copy to Photos", systemImage: "checkmark.circle.fill")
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
            } else if model.isBusy || model.isSaving {
                Button("Cancel", role: .cancel) { model.cancel() }
                    .buttonStyle(.picnicSecondary)
                    .disabled(model.isSaving)
            } else if result != nil {
                Button {
                    Task {
                        if let outcome = await model.save(mode) {
                            ShrinkPipeline.record(outcome, context: modelContext)
                            LivePhotoLibraryModel.shared.markShrunk(item.id)
                            askArchive = true
                        }
                    }
                } label: {
                    Label("Save copy", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.picnicPrimary)
                .disabled(isQueued)
            } else {
                Button {
                    Task { await model.preview(mode) }
                } label: {
                    Label(mode == .stillOnly ? "Preview still" : "Preview compressed copy", systemImage: "eye")
                }
                .buttonStyle(.picnicPrimary)
                .disabled(isQueued)
            }

            if model.outcome == nil {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if result == nil {
                        Text("Nothing is saved until you've seen the result.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                    if item.needsDownload {
                        Label("This Live Photo is in iCloud and downloads first.", systemImage: "icloud.and.arrow.down")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                    ShrinkPreservedNote()
                    LivePhotoCaveatNote()
                    if isQueued {
                        Text("This Live Photo is already in the shrink queue.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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

    private func archiveOriginal() {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
        modelContext.setDecision(.archived, for: asset, knownByteSize: item.bytes)
        try? modelContext.save()
        Haptics.success()
        withPicnicAnimation { archived = true }
    }
}

/// Before and after of the still, sharing one zoom and position so a pinch on a detail can be flipped between
/// the two. Pinch or double-tap to zoom, drag to look around while zoomed.
struct LivePhotoCompareView: View {
    let before: UIImage
    let after: UIImage
    let aspectRatio: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsAfter = true
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero

    private let maxScale: CGFloat = 8

    var body: some View {
        VStack(spacing: Spacing.sm) {
            GeometryReader { proxy in
                Image(uiImage: showsAfter ? after : before)
                    .resizable()
                    .scaledToFit()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(scale * pinch)
                    .offset(x: offset.width + pan.width, y: offset.height + pan.height)
                    .contentShape(Rectangle())
                    .gesture(magnify(in: proxy.size))
                    .gesture(drag(in: proxy.size), including: scale > 1 ? .all : .subviews)
                    .onTapGesture(count: 2) {
                        withAnimation(Motion.resolve(Motion.card, reduceMotion: reduceMotion)) {
                            if scale > 1 {
                                scale = 1
                                offset = .zero
                            } else {
                                scale = 3
                            }
                        }
                    }
                    .accessibilityLabel(showsAfter ? "Compressed photo" : "Original photo")
                    .accessibilityAddTraits(.isImage)
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(alignment: .topLeading) {
                Text(showsAfter ? "After" : "Before")
                    .font(PicnicFont.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(Spacing.sm)
                    .allowsHitTesting(false)
            }

            Picker("Show", selection: $showsAfter) {
                Text("Before").tag(false)
                Text("After").tag(true)
            }
            .pickerStyle(.segmented)

            Text("Pinch to zoom in, then flip between before and after on the same spot.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                let newScale = min(maxScale, max(1, scale * value.magnification))
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    scale = newScale
                    offset = newScale == 1 ? .zero : clamped(offset, scale: newScale, in: size)
                }
            }
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture()
            .updating($pan) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                let moved = CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height)
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    offset = clamped(moved, scale: scale, in: size)
                }
            }
    }

    private func clamped(_ value: CGSize, scale: CGFloat, in size: CGSize) -> CGSize {
        let maxX = size.width * (scale - 1) / 2
        let maxY = size.height * (scale - 1) / 2
        return CGSize(
            width: min(maxX, max(-maxX, value.width)),
            height: min(maxY, max(-maxY, value.height))
        )
    }
}
