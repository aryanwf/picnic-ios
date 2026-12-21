import Foundation
import Photos
import SwiftData

/// Smaller copies saved by Video Shrink. Shrinking is an explicit "keep this video", so a copy is stored as
/// kept and linked to its original through `AssetRecord.shrunkFromAssetID`.
enum ShrunkCopy {
    /// The exporter writes `Picnic-Shrink-<UUID>.mov`, and Photos keeps that name as the copy's original filename.
    static let filePrefix = "Picnic-Shrink-"

    /// True if one of the asset's resources came from the Video Shrink exporter.
    static func hasShrinkFilename(_ resources: [PHAssetResource]) -> Bool {
        resources.contains { $0.originalFilename.hasPrefix(filePrefix) }
    }
}

extension ModelContext {
    /// Stores a freshly saved shrink copy as kept, linked to `original`, with the original's favorite mirrored.
    /// `originalBytes` is the original's size, so the record can remember how much the shrink saved.
    @discardableResult
    func recordShrunkCopy(copyID: String, of original: PHAsset, bytes: Int64, originalBytes: Int64? = nil) -> AssetRecord {
        let record: AssetRecord
        if let copy = PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject {
            record = upsertAssetRecord(for: copy, knownByteSize: bytes)
        } else if let existing = assetRecord(id: copyID) {
            record = existing
        } else {
            record = AssetRecord(
                assetID: copyID,
                creationDate: original.creationDate,
                mediaType: PHAssetMediaType.video.rawValue,
                byteSize: max(0, bytes),
                latitude: original.location?.coordinate.latitude,
                longitude: original.location?.coordinate.longitude,
                isFavorite: original.isFavorite
            )
            insert(record)
        }
        record.decision = .kept
        record.shrunkFromAssetID = original.localIdentifier
        if let originalBytes, originalBytes > 0, bytes > 0 {
            record.shrinkSavedBytes = max(0, originalBytes - bytes)
        }
        if original.isFavorite || assetRecord(id: original.localIdentifier)?.isFavorite == true {
            record.isFavorite = true
        }
        return record
    }

    /// The original after a shrink: the user reviewed it in the shrink flow, so an unsorted original becomes
    /// kept. An existing decision (kept, archived, later) is left alone; "Archive the original" sets archived.
    func markOriginalReviewedAfterShrink(_ original: PHAsset) {
        let record = upsertAssetRecord(for: original)
        if record.decision == .undecided {
            record.decision = .kept
        }
    }

    /// IDs of the assets known to be shrink copies.
    func shrunkCopyIDs() -> Set<String> {
        Set(shrunkCopyRecords().map(\.assetID))
    }

    /// IDs of the originals that already have a shrink copy.
    func shrunkOriginalIDs() -> Set<String> {
        Set(shrunkCopyRecords().compactMap(\.shrunkFromAssetID).filter { !$0.isEmpty })
    }

    /// Total bytes saved by every shrink so far.
    func totalShrinkSavedBytes() -> Int64 {
        shrunkCopyRecords().shrinkSavedTotal
    }

    private func shrunkCopyRecords() -> [AssetRecord] {
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.shrunkFromAssetID != nil })
        return (try? fetch(descriptor)) ?? []
    }
}

extension Sequence where Element == AssetRecord {
    /// Sum of `shrinkSavedBytes` (copies from before it was tracked count as 0).
    var shrinkSavedTotal: Int64 {
        reduce(Int64(0)) { $0 + Swift.max(0, $1.shrinkSavedBytes ?? 0) }
    }
}
