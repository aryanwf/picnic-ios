import Foundation
import Observation
import Photos
import SwiftData

/// An edited photo that Photos still keeps the untouched original of, next to the rendered edit.
struct EditedPhotoItem: Identifiable, Hashable, Sendable {
    let id: String
    let creationDate: Date?
    let modificationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let isFavorite: Bool
    /// Every resource of the asset (original, edit, adjustment data), nil when the sizes can't be read.
    let totalBytes: Int64?
    /// The rendered edit (`.fullSizePhoto`), which becomes the new photo.
    let editBytes: Int64?
    /// What keeping only the edit frees, roughly the original's resources. 0 when the sizes can't be read.
    let estimatedSaving: Int64

    /// "4.2 MB", or nil when the saving is unknown.
    var savingText: String? {
        estimatedSaving > 0 ? ByteFormatter.string(estimatedSaving) : nil
    }
}

/// Why an edited asset isn't offered.
enum EditedPhotoSkip: Hashable, Sendable {
    /// Live Photos keep a paired video: flattening only the still would lose the motion.
    case livePhoto
    case video
    /// RAW + JPEG pairs: the RAW would be lost.
    case rawPair
}

/// What the scan decided about one edited asset.
enum EditedPhotoVerdict: Sendable {
    case eligible(EditedPhotoItem)
    case skipped(EditedPhotoSkip)
    case notApplicable
}

/// The result of one library scan.
struct EditedPhotoScan: Sendable {
    var items: [EditedPhotoItem] = []
    var skippedLivePhotos = 0
    var skippedVideos = 0
    var skippedRawPairs = 0

    var totalSaving: Int64 {
        items.reduce(Int64(0)) { $0 + $1.estimatedSaving }
    }

    var skippedCount: Int { skippedLivePhotos + skippedVideos + skippedRawPairs }
}

/// Reads resource sizes without ever trapping. `fileSize` isn't public API, so it's only read when the
/// resource actually answers to it (an unknown KVC key would raise an exception and crash the app).
enum FlattenResources {
    /// Saved edits are named `Picnic-Edit-<original name>`, and Photos keeps that as the copy's filename.
    static let filePrefix = "Picnic-Edit-"

    private static let fileSizeKey = "fileSize"

    static func fileSize(of resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: NSSelectorFromString(fileSizeKey)) else { return nil }
        guard let number = resource.value(forKey: fileSizeKey) as? NSNumber else { return nil }
        let value = number.int64Value
        return value > 0 ? value : nil
    }

    /// Sum of the sizes, or nil if any one of them is unknown.
    static func totalSize(of resources: [PHAssetResource]) -> Int64? {
        var total: Int64 = 0
        for resource in resources {
            guard let size = fileSize(of: resource) else { return nil }
            total += size
        }
        return total
    }

    /// True if a resource was written by "Keep only edits".
    static func hasFlattenFilename(_ resources: [PHAssetResource]) -> Bool {
        resources.contains { $0.originalFilename.hasPrefix(filePrefix) }
    }
}

/// Finds edited photos whose original can go. Assets are first filtered on `hasAdjustments` (no resource
/// reads), then only edited ones have their resources inspected. Verdicts are cached per asset until its
/// modification date changes, so a second scan is nearly free. Call `scan` off the main thread.
enum EditedPhotoScanner {
    private static let cache = VerdictCache()

    static func scan(excluding excluded: Set<String>, progress: @escaping @Sendable (Double) -> Void) -> EditedPhotoScan {
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.includeHiddenAssets = false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: options)
        let count = assets.count
        var scan = EditedPhotoScan()
        guard count > 0 else {
            progress(1)
            return scan
        }

        var edited: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in
            if asset.hasAdjustments && !excluded.contains(asset.localIdentifier) {
                edited.append(asset)
            }
        }

        let step = max(1, edited.count / 50)
        for (index, asset) in edited.enumerated() {
            switch verdict(for: asset) {
            case let .eligible(item):
                scan.items.append(item)
            case .skipped(.livePhoto):
                scan.skippedLivePhotos += 1
            case .skipped(.video):
                scan.skippedVideos += 1
            case .skipped(.rawPair):
                scan.skippedRawPairs += 1
            case .notApplicable:
                break
            }
            if index % step == 0 {
                progress(Double(index + 1) / Double(edited.count))
            }
        }
        progress(1)
        scan.items.sort { lhs, rhs in
            if lhs.estimatedSaving != rhs.estimatedSaving { return lhs.estimatedSaving > rhs.estimatedSaving }
            return (lhs.creationDate ?? .distantPast) > (rhs.creationDate ?? .distantPast)
        }
        return scan
    }

    /// The cached verdict, or a fresh one from the asset's resources.
    static func verdict(for asset: PHAsset) -> EditedPhotoVerdict {
        let id = asset.localIdentifier
        if let cached = cache.verdict(for: id, modificationDate: asset.modificationDate) {
            return cached
        }
        let fresh = classify(asset, resources: PHAssetResource.assetResources(for: asset))
        cache.store(fresh, for: id, modificationDate: asset.modificationDate)
        return fresh
    }

    /// Decides from the resources alone. An eligible photo has adjustment data, a rendered full-size photo and
    /// the original photo, and nothing that flattening would lose (a paired video or a RAW alternate).
    static func classify(_ asset: PHAsset, resources: [PHAssetResource]) -> EditedPhotoVerdict {
        let types = Set(resources.map(\.type))
        guard types.contains(.adjustmentData) else { return .notApplicable }
        if FlattenResources.hasFlattenFilename(resources) { return .notApplicable }

        if asset.mediaType == .video {
            return types.contains(.fullSizeVideo) ? .skipped(.video) : .notApplicable
        }
        guard asset.mediaType == .image else { return .notApplicable }
        guard let render = resources.first(where: { $0.type == .fullSizePhoto }), types.contains(.photo) else {
            return .notApplicable
        }
        if asset.mediaSubtypes.contains(.photoLive)
            || types.contains(.pairedVideo)
            || types.contains(.fullSizePairedVideo)
            || types.contains(.adjustmentBasePairedVideo) {
            return .skipped(.livePhoto)
        }
        if types.contains(.alternatePhoto) {
            return .skipped(.rawPair)
        }

        let total = FlattenResources.totalSize(of: resources)
        let edit = FlattenResources.fileSize(of: render)
        let saving: Int64
        if let total, let edit {
            saving = max(0, total - edit)
        } else {
            // Without every size, count only what's known about the original's own resources.
            let originals = resources.filter { $0.type == .photo || $0.type == .adjustmentBasePhoto || $0.type == .adjustmentData }
            saving = originals.compactMap { FlattenResources.fileSize(of: $0) }.reduce(Int64(0), +)
        }

        return .eligible(EditedPhotoItem(
            id: asset.localIdentifier,
            creationDate: asset.creationDate,
            modificationDate: asset.modificationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            isFavorite: asset.isFavorite,
            totalBytes: total,
            editBytes: edit,
            estimatedSaving: saving
        ))
    }
}

/// Thread-safe verdict cache keyed by asset ID and modification date.
private final class VerdictCache: @unchecked Sendable {
    private struct Entry {
        let modificationDate: Date?
        let verdict: EditedPhotoVerdict
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func verdict(for id: String, modificationDate: Date?) -> EditedPhotoVerdict? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[id], entry.modificationDate == modificationDate else { return nil }
        return entry.verdict
    }

    func store(_ verdict: EditedPhotoVerdict, for id: String, modificationDate: Date?) {
        lock.lock()
        entries[id] = Entry(modificationDate: modificationDate, verdict: verdict)
        lock.unlock()
    }
}

/// Drives the scan for the review screen.
@MainActor
@Observable
final class EditedPhotosModel {
    enum State: Equatable {
        case idle
        case scanning(Double)
        case loaded
    }

    private(set) var state: State = .idle
    private(set) var scan = EditedPhotoScan()
    @ObservationIgnored private var generation = 0

    var items: [EditedPhotoItem] { scan.items }

    /// Rescans the library, leaving out anything already in the Archive, flattened copies and originals
    /// that already have a copy.
    func reload(context: ModelContext) async {
        generation &+= 1
        let token = generation
        if case .loaded = state {} else { state = .scanning(0) }
        let excluded = context.flattenExcludedIDs()
        let result = await Task.detached(priority: .userInitiated) { () -> EditedPhotoScan in
            EditedPhotoScanner.scan(excluding: excluded) { value in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, case .scanning = self.state else { return }
                    self.state = .scanning(value)
                }
            }
        }.value
        guard token == generation else { return }
        scan = result
        state = .loaded
    }
}
