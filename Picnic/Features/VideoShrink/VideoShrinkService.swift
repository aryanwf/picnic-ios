import AVFoundation
import CoreLocation
import Foundation
import OSLog
import Photos
import SwiftData

/// A video in the library with its on-disk size and the estimated saving at the recommended preset.
struct ShrinkVideoItem: Identifiable, Hashable, Sendable {
    /// A video whose estimated saving is at least this counts as a "big win" (and toward the tab badge).
    static let bigWinBytes: Int64 = 50_000_000

    let id: String
    let bytes: Int64
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
    let date: Date?
    /// Used to reuse a cached measurement until the asset changes.
    let modificationDate: Date?
    /// Recorded in slow motion (`PHAssetMediaSubtype.videoHighFrameRate`).
    let isSlowMo: Bool
    /// The file came from Video Shrink (see `ShrunkCopy.filePrefix`).
    let hasShrinkFilename: Bool
    /// Output size at `ShrinkPreset.recommended`.
    private(set) var estimatedBytes: Int64 = 0
    /// `bytes - estimatedBytes`, never negative.
    private(set) var estimatedSaving: Int64 = 0

    /// Reads the asset's resources (file sizes only, never the video), so call it off the main thread.
    init(asset: PHAsset) {
        let resources = PHAssetResource.assetResources(for: asset)
        var total: Int64 = 0
        for resource in resources {
            total += (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
        }
        id = asset.localIdentifier
        bytes = total
        duration = asset.duration
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        date = asset.creationDate
        modificationDate = asset.modificationDate
        isSlowMo = asset.mediaSubtypes.contains(.videoHighFrameRate)
        hasShrinkFilename = ShrunkCopy.hasShrinkFilename(resources)
        estimatedBytes = ShrinkPreset.recommended.estimatedBytes(for: self, seconds: duration)
        estimatedSaving = max(0, bytes - estimatedBytes)
    }

    var shortSide: Int { min(pixelWidth, pixelHeight) }

    var is4K: Bool { shortSide >= 2160 }

    var isBigWin: Bool { estimatedSaving >= Self.bigWinBytes }

    var resolutionLabel: String {
        switch shortSide {
        case 2160...: return "4K"
        case 1440..<2160: return "1440p"
        case 1080..<1440: return "1080p"
        case 720..<1080: return "720p"
        default: return "\(shortSide)p"
        }
    }

    var durationText: String { ShrinkFormat.duration(duration) }

    /// Average bitrate in bits per second.
    var bitrate: Double {
        guard duration > 0 else { return 0 }
        return Double(bytes) * 8 / duration
    }
}

/// Re-encode presets. AVFoundation has no HEVC 720p preset, so 720p uses H.264.
enum ShrinkPreset: String, CaseIterable, Identifiable {
    case hevc1080, p720, hevcOriginal

    /// The preset behind one-tap shrinks and every estimate outside the detail screen.
    static let recommended: ShrinkPreset = .hevc1080

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hevc1080: return "1080p · HEVC"
        case .p720: return "720p"
        case .hevcOriginal: return "Original size · HEVC"
        }
    }

    var detail: String {
        switch self {
        case .hevc1080: return "Great quality, much smaller. Best for 4K videos."
        case .p720: return "Smallest file. Fine for phones and chats."
        case .hevcOriginal: return "Keeps the resolution. Helps most with older H.264 videos."
        }
    }

    var presetName: String {
        switch self {
        case .hevc1080: return AVAssetExportPresetHEVC1920x1080
        case .p720: return AVAssetExportPreset1280x720
        case .hevcOriginal: return AVAssetExportPresetHEVCHighestQuality
        }
    }

    /// Rough output size for `seconds` of `item`. Never more than the original share of the file.
    func estimatedBytes(for item: ShrinkVideoItem, seconds: TimeInterval) -> Int64 {
        guard item.duration > 0, seconds > 0 else { return 0 }
        let fraction = min(1, seconds / item.duration)
        let originalShare = Double(item.bytes) * fraction
        let audio = 160_000.0
        let video: Double
        switch self {
        case .hevc1080:
            video = item.shortSide > 1080 ? 7_500_000 : min(7_500_000, item.bitrate * 0.6)
        case .p720:
            video = item.shortSide > 720 ? 4_500_000 : min(4_500_000, item.bitrate * 0.8)
        case .hevcOriginal:
            video = item.bitrate * 0.6
        }
        let estimate = (video + audio) * seconds / 8
        return Int64(min(originalShare, estimate))
    }

    /// Estimated saving for the whole of `item`.
    func estimatedSaving(for item: ShrinkVideoItem) -> Int64 {
        max(0, item.bytes - estimatedBytes(for: item, seconds: item.duration))
    }
}

enum ShrinkFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Cancels whatever step of a shrink is running: the iCloud download or the export.
@MainActor
final class ShrinkHandle {
    private(set) var isCancelled = false
    fileprivate var session: AVAssetExportSession?
    /// Set from inside the PhotoKit request call, so it lives in a plain box rather than on the actor.
    fileprivate let request = RequestIDBox()
    /// Stops work that isn't an export session or a video request (Live Photo downloads and rebuilds).
    var cancelHandler: (() -> Void)?

    func cancel() {
        isCancelled = true
        session?.cancelExport()
        cancelHandler?()
        if let requestID = request.value {
            PHImageManager.default().cancelImageRequest(requestID)
        }
        // PhotoKit doesn't promise to call the result handler for a cancelled request, so finish the wait here.
        request.onCancel?()
    }
}

final class RequestIDBox: @unchecked Sendable {
    var value: PHImageRequestID?
    var onCancel: (() -> Void)?
}

/// Resumes a continuation exactly once, whichever of PhotoKit's handler or a cancel gets there first.
private final class AVAssetResumer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AVAsset?, Never>?

    init(_ continuation: CheckedContinuation<AVAsset?, Never>) {
        self.continuation = continuation
    }

    func resume(_ asset: AVAsset?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: asset)
    }
}

/// Where a running shrink is.
enum ShrinkPhase: Equatable {
    case preparing
    /// Downloading the original from iCloud, 0...1.
    case downloading(Double)
    /// Re-encoding, 0...1.
    case exporting(Double)
    /// Adding the copy to Photos.
    case saving
}

/// What a finished shrink produced.
struct ShrinkOutcome: Hashable, Sendable {
    let originalID: String
    /// `localIdentifier` of the saved copy (nil if Photos didn't report one).
    let copyID: String?
    let originalBytes: Int64
    let copyBytes: Int64

    var savedBytes: Int64 { max(0, originalBytes - copyBytes) }
}

/// Why a shrink stopped.
enum ShrinkFailure: LocalizedError, Equatable {
    case missing
    case loadFailed
    case notEnoughSpace(needed: Int64, available: Int64)
    case unsupportedPreset
    case exportFailed(String)
    case notSmaller
    case saveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missing:
            return "This video is no longer in your library."
        case .loadFailed:
            return "Couldn't load this video. If it's in iCloud, check your connection."
        case let .notEnoughSpace(needed, available):
            return "Not enough free space. Shrinking this one needs about \(ByteFormatter.string(needed)) free and only \(ByteFormatter.string(available)) is available. Empty the Archive or free some space, then try again."
        case .unsupportedPreset:
            return "This video can't be converted with that setting."
        case let .exportFailed(message):
            return message
        case .notSmaller:
            return "The new copy wasn't any smaller, so nothing was saved. Try a lower setting."
        case let .saveFailed(message):
            return "Couldn't save the new copy: \(message)"
        case .cancelled:
            return "Cancelled."
        }
    }
}

enum VideoShrinkService {
    /// Headroom kept free on top of what an export needs, so the phone never runs completely full.
    static let spaceMargin: Int64 = 200_000_000

    /// The video's `AVAsset`. Downloads from iCloud if needed, reporting `progress` (0...1) on the main thread.
    /// `handle` can cancel the request.
    @MainActor
    static func loadAVAsset(
        for asset: PHAsset,
        version: PHVideoRequestOptionsVersion = .current,
        allowNetwork: Bool = true,
        handle: ShrinkHandle? = nil,
        progress: ((Double) -> Void)? = nil
    ) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .highQualityFormat
        options.version = version
        if let progress {
            options.progressHandler = { value, _, _, _ in
                DispatchQueue.main.async { progress(value) }
            }
        }
        let box = handle?.request
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<AVAsset?, Never>) in
            let resumer = AVAssetResumer(continuation)
            let requestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                resumer.resume(avAsset)
            }
            box?.value = requestID
            box?.onCancel = { resumer.resume(nil) }
        }
        box?.value = nil
        box?.onCancel = nil
        return result
    }

    static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Free space on the device for things the user asked for (nil if the system doesn't say).
    static func availableCapacity() -> Int64? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }

    /// Space one shrink needs: the export's temporary file plus the copy Photos imports from it (so the estimate
    /// twice), the original itself if it has to come down from iCloud first, and `spaceMargin`.
    static func requiredSpace(for item: ShrinkVideoItem, preset: ShrinkPreset, seconds: TimeInterval, needsDownload: Bool) -> Int64 {
        let estimate = max(preset.estimatedBytes(for: item, seconds: seconds), 1)
        return estimate * 2 + (needsDownload ? item.bytes : 0) + spaceMargin
    }

    /// The metadata to embed in the exported file: the source file's own items (date, ISO 6709 location and
    /// accuracy, make, model, software, …) minus stale ones, with the date and location filled in or corrected from
    /// Photos. Slow-motion and some edited videos load as a composition with no metadata, so then the items come
    /// from the original file, if it's on the device (never downloaded just for this).
    @MainActor
    static func exportMetadata(for source: AVAsset, original: PHAsset) async -> [AVMetadataItem] {
        var entries = await ShrinkMetadata.entries(of: source)
        if !(source is AVURLAsset),
           let file = await loadAVAsset(for: original, version: .original, allowNetwork: false) {
            let fileEntries = await ShrinkMetadata.entries(of: file)
            let present = Set(entries.map(\.identifier))
            entries += fileEntries.filter { !present.contains($0.identifier) }
        }
        let library = ShrinkMetadata.Library(creationDate: original.creationDate, location: original.location)
        return ShrinkMetadata.exportItems(from: entries, library: library)
    }

    /// Saves the video as a new asset with the original's date, location (the full `CLLocation`: altitude, course,
    /// speed and timestamp included), favorite and hidden state, in the same albums as the original.
    /// Returns the new asset's `localIdentifier` (nil if Photos didn't report one).
    ///
    /// A Photos change block is all or nothing, so if adding to an album sinks the save, the copy is saved again
    /// without albums (date, location, favorite and hidden still set), then added to each album on its own.
    static func saveCopy(at url: URL, like original: PHAsset) async throws -> String? {
        let attributes = ShrinkCopyAttributes(original)
        let albums = editableAlbums(containing: original)
        do {
            return try await createCopy(at: url, attributes: attributes, albums: albums)
        } catch {
            guard !albums.isEmpty else { throw error }
            shrinkLog.error("Saving the copy into \(albums.count) album(s) failed (\(error.localizedDescription, privacy: .public)), saving without albums")
            let copyID = try await createCopy(at: url, attributes: attributes, albums: [])
            if let copyID {
                await addToAlbums(copyID, albums: albums)
            }
            return copyID
        }
    }

    /// The original's user albums that can take new items (not smart, shared or synced albums).
    static func editableAlbums(containing asset: PHAsset) -> [PHAssetCollection] {
        let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var albums: [PHAssetCollection] = []
        collections.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                albums.append(collection)
            }
        }
        return albums
    }

    private static func createCopy(at url: URL, attributes: ShrinkCopyAttributes, albums: [PHAssetCollection]) async throws -> String? {
        let created = CreatedIdentifier()
        try await PHPhotoLibrary.shared().performChanges {
            guard let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) else { return }
            created.requested = true
            attributes.apply(to: request)
            guard let placeholder = request.placeholderForCreatedAsset else { return }
            created.value = placeholder.localIdentifier
            for album in albums {
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
            }
        }
        guard created.requested else { throw SaveCopyError.rejected }
        return created.value
    }

    /// Best effort, one album at a time, so one that refuses doesn't keep the copy out of the others.
    private static func addToAlbums(_ copyID: String, albums: [PHAssetCollection]) async {
        guard let copy = PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject else { return }
        for album in albums {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([copy] as NSArray)
                }
            } catch {
                shrinkLog.error("Couldn't add the copy to an album: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// What a shrunk copy takes over from its original in Photos.
struct ShrinkCopyAttributes: @unchecked Sendable {
    let creationDate: Date?
    let location: CLLocation?
    let isFavorite: Bool
    let isHidden: Bool

    init(_ original: PHAsset) {
        creationDate = original.creationDate
        location = original.location
        isFavorite = original.isFavorite
        isHidden = original.isHidden
    }

    func apply(to request: PHAssetChangeRequest) {
        request.creationDate = creationDate
        request.location = location
        request.isFavorite = isFavorite
        request.isHidden = isHidden
    }
}

private enum SaveCopyError: LocalizedError {
    case rejected

    var errorDescription: String? {
        "Photos didn't accept the new file."
    }
}

let shrinkLog = Logger(subsystem: "com.aryanwf.picnic", category: "VideoShrink")

/// The one shrink code path. The detail screen (custom preset and trim) and the batch queue (one-tap and
/// "Shrink all") both export through `shrink` and store the result through `record`, so a copy is always saved
/// with the original's metadata, marked kept, linked to its original with the bytes saved, and the original
/// counts as reviewed.
@MainActor
enum ShrinkPipeline {
    /// Checks free space, loads (downloads) the video, re-encodes it with `preset` (and `trim`, in seconds), then
    /// saves the copy to Photos. Pass `asset`/`avAsset` when they're already loaded. `needsDownload` (the video is
    /// only in iCloud) makes the space check include the original.
    static func shrink(
        item: ShrinkVideoItem,
        preset: ShrinkPreset,
        trim: ClosedRange<Double>? = nil,
        asset knownAsset: PHAsset? = nil,
        avAsset knownAVAsset: AVAsset? = nil,
        needsDownload: Bool = false,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<ShrinkOutcome, ShrinkFailure> {
        onPhase(.preparing)
        if handle.isCancelled { return .failure(.cancelled) }
        guard let asset = knownAsset ?? PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
            return .failure(.missing)
        }

        let seconds = trim.map { $0.upperBound - $0.lowerBound } ?? item.duration
        let needed = VideoShrinkService.requiredSpace(
            for: item,
            preset: preset,
            seconds: seconds,
            needsDownload: knownAVAsset == nil && needsDownload
        )
        if let available = VideoShrinkService.availableCapacity(), available < needed {
            return .failure(.notEnoughSpace(needed: needed, available: available))
        }

        let source: AVAsset
        if let knownAVAsset {
            source = knownAVAsset
        } else {
            let loaded = await VideoShrinkService.loadAVAsset(for: asset, handle: handle) { value in
                onPhase(.downloading(value))
            }
            guard let loaded else {
                return .failure(handle.isCancelled ? .cancelled : .loadFailed)
            }
            source = loaded
        }
        if handle.isCancelled { return .failure(.cancelled) }

        guard let session = AVAssetExportSession(asset: source, presetName: preset.presetName) else {
            return .failure(.unsupportedPreset)
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(ShrunkCopy.filePrefix + UUID().uuidString)
            .appendingPathExtension("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        session.outputURL = url
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = true
        // Always set (even when empty): left nil, the exporter decides on its own what survives.
        session.metadata = await VideoShrinkService.exportMetadata(for: source, original: asset)
        if handle.isCancelled { return .failure(.cancelled) }
        if let trim {
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: trim.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: trim.upperBound, preferredTimescale: 600)
            )
        }
        handle.session = session
        onPhase(.exporting(0))

        let poll = Task { @MainActor in
            while !Task.isCancelled {
                onPhase(.exporting(Double(session.progress)))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        poll.cancel()
        handle.session = nil

        switch session.status {
        case .completed:
            break
        case .cancelled:
            return .failure(.cancelled)
        default:
            if handle.isCancelled { return .failure(.cancelled) }
            return .failure(.exportFailed(session.error?.localizedDescription ?? "The export failed."))
        }

        let bytes = VideoShrinkService.fileSize(at: url)
        if trim == nil && bytes >= item.bytes {
            return .failure(.notSmaller)
        }

        onPhase(.saving)
        do {
            let copyID = try await VideoShrinkService.saveCopy(at: url, like: asset)
            return .success(ShrinkOutcome(originalID: asset.localIdentifier, copyID: copyID, originalBytes: item.bytes, copyBytes: bytes))
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }
    }

    /// Stores a finished shrink: the copy is kept (shrinking is a "keep this video") and linked to its original
    /// with the bytes saved, so Explore, decks and the basket count it as sorted. An unsorted original counts as
    /// reviewed (kept); an existing decision is left alone.
    static func record(_ outcome: ShrinkOutcome, context: ModelContext) {
        guard let original = PHAsset.fetchAssets(withLocalIdentifiers: [outcome.originalID], options: nil).firstObject else { return }
        if let copyID = outcome.copyID {
            context.recordShrunkCopy(copyID: copyID, of: original, bytes: outcome.copyBytes, originalBytes: outcome.originalBytes)
        }
        context.markOriginalReviewedAfterShrink(original)
        try? context.save()
    }

    /// Moves the originals of `outcomes` to the Archive. Nothing is deleted until the user empties it.
    static func archiveOriginals(of outcomes: [ShrinkOutcome], context: ModelContext) {
        guard !outcomes.isEmpty else { return }
        let sizes = Dictionary(outcomes.map { ($0.originalID, $0.originalBytes) }, uniquingKeysWith: { first, _ in first })
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(sizes.keys), options: nil)
        var found: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in found.append(asset) }
        for asset in found {
            context.setDecision(.archived, for: asset, knownByteSize: sizes[asset.localIdentifier])
        }
        try? context.save()
    }
}

/// Carries the placeholder ID out of the `performChanges` block, which runs on Photos' own queue.
private final class CreatedIdentifier: @unchecked Sendable {
    var value: String?
    var requested = false
}
