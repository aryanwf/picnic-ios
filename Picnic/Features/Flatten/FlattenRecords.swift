import Foundation
import Photos
import SwiftData

/// Copies saved by "Keep only edits". The copy is the user's explicit choice, so it's stored as kept and linked
/// to its original through `AssetRecord.flattenedFromAssetID`. The original goes to the Archive.
extension ModelContext {
    /// Stores a freshly saved edit as kept, linked to `original`, with the original's favorite mirrored.
    @discardableResult
    func recordFlattenedCopy(copyID: String, of original: PHAsset, copyBytes: Int64?, savedBytes: Int64) -> AssetRecord {
        let record: AssetRecord
        if let copy = PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject {
            record = upsertAssetRecord(for: copy, knownByteSize: copyBytes)
        } else if let existing = assetRecord(id: copyID) {
            record = existing
        } else {
            record = AssetRecord(
                assetID: copyID,
                creationDate: original.creationDate,
                mediaType: PHAssetMediaType.image.rawValue,
                byteSize: max(0, copyBytes ?? 0),
                latitude: original.location?.coordinate.latitude,
                longitude: original.location?.coordinate.longitude,
                isFavorite: original.isFavorite
            )
            insert(record)
        }
        record.decision = .kept
        record.flattenedFromAssetID = original.localIdentifier
        record.flattenSavedBytes = max(0, savedBytes)
        if original.isFavorite || assetRecord(id: original.localIdentifier)?.isFavorite == true {
            record.isFavorite = true
        }
        return record
    }

    /// Records of every copy made by "Keep only edits".
    func flattenedCopyRecords() -> [AssetRecord] {
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.flattenedFromAssetID != nil })
        return (try? fetch(descriptor)) ?? []
    }

    /// Assets the scan leaves out: flattened copies, originals that already have a copy, and anything already
    /// waiting in the Archive.
    func flattenExcludedIDs() -> Set<String> {
        var ids = Set<String>()
        for record in flattenedCopyRecords() {
            ids.insert(record.assetID)
            if let original = record.flattenedFromAssetID, !original.isEmpty {
                ids.insert(original)
            }
        }
        for record in assetRecords(withDecision: .archived) {
            ids.insert(record.assetID)
        }
        return ids
    }

    /// Total bytes saved by keeping only edits.
    func totalFlattenSavedBytes() -> Int64 {
        flattenedCopyRecords().reduce(Int64(0)) { $0 + max(0, $1.flattenSavedBytes ?? 0) }
    }
}
