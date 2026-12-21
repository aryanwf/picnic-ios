import CoreLocation
import Foundation
import OSLog
import Photos
import SwiftData

/// One-time check of copies made by earlier versions: a linked copy (`AssetRecord.shrunkFromAssetID`, which
/// `ShrunkCopyBackfill` also sets for `Picnic-Shrink-*.mov` files whose original it finds) gets its original's
/// date, location and favorite back in Photos if they're missing or differ.
///
/// Only the Photos-level values can be repaired. The date and location embedded in those older files stay as they
/// were exported; fixing those would mean exporting the videos again.
@MainActor
enum ShrunkCopyRepair {
    static let doneKey = "picnic.shrunkCopyRepair.v1"

    struct Counts: Sendable {
        var linked = 0
        /// Copies without a known original (left alone).
        var unlinked = 0
        /// The copy or its original is no longer in the library.
        var missing = 0
        var alreadyRight = 0
        var fixed = 0
        var failed = 0
    }

    private struct Link: Sendable {
        let copyID: String
        let originalID: String
    }

    private struct Fix: @unchecked Sendable {
        let copyID: String
        let creationDate: Date?
        let location: CLLocation?
        let favorite: Bool
    }

    /// Run after `ShrunkCopyBackfill`, so copies it links are included.
    static func runIfNeeded(photos: PhotoLibraryService, context: ModelContext) async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey), photos.authorization.canRead else { return }
        // With limited access only part of the library is visible, so run again once access is full.
        let isComplete = photos.authorization == .authorized

        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.shrunkFromAssetID != nil })
        guard let records = try? context.fetch(descriptor) else { return }
        var links: [Link] = []
        var unlinked = 0
        for record in records {
            if let originalID = record.shrunkFromAssetID, !originalID.isEmpty {
                links.append(Link(copyID: record.assetID, originalID: originalID))
            } else {
                unlinked += 1
            }
        }

        let planned = await Task.detached(priority: .utility) { plan(links) }.value
        if Task.isCancelled { return }
        var counts = planned.counts
        counts.unlinked = unlinked

        for fix in planned.fixes {
            if Task.isCancelled { return }
            if await apply(fix) {
                counts.fixed += 1
                if let record = context.assetRecord(id: fix.copyID) {
                    if let date = fix.creationDate { record.creationDate = date }
                    if let location = fix.location {
                        record.latitude = location.coordinate.latitude
                        record.longitude = location.coordinate.longitude
                    }
                    if fix.favorite { record.isFavorite = true }
                }
            } else {
                counts.failed += 1
            }
        }
        if counts.fixed > 0 {
            try? context.save()
        }

        shrinkLog.notice("Shrunk copy repair: \(counts.linked) linked, \(counts.unlinked) unlinked, \(counts.missing) missing, \(counts.alreadyRight) already right, \(counts.fixed) fixed, \(counts.failed) failed")
        if isComplete {
            defaults.set(true, forKey: doneKey)
        }
    }

    /// Compares each copy with its original. Never clears a value on the copy and never unfavorites it, so a
    /// later edit the user made to the copy is kept unless the original says otherwise.
    private nonisolated static func plan(_ links: [Link]) -> (fixes: [Fix], counts: Counts) {
        var counts = Counts()
        counts.linked = links.count
        guard !links.isEmpty else { return ([], counts) }

        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        let ids = Array(Set(links.flatMap { [$0.copyID, $0.originalID] }))
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }

        var fixes: [Fix] = []
        for link in links {
            guard let copy = assets[link.copyID], let original = assets[link.originalID] else {
                counts.missing += 1
                continue
            }
            var date: Date?
            if let wanted = original.creationDate,
               copy.creationDate.map({ abs($0.timeIntervalSince(wanted)) > 1 }) ?? true {
                date = wanted
            }
            var location: CLLocation?
            if let wanted = original.location,
               copy.location.map({ $0.distance(from: wanted) > 1 }) ?? true {
                location = wanted
            }
            let favorite = original.isFavorite && !copy.isFavorite
            if date == nil && location == nil && !favorite {
                counts.alreadyRight += 1
            } else {
                fixes.append(Fix(copyID: link.copyID, creationDate: date, location: location, favorite: favorite))
            }
        }
        return (fixes, counts)
    }

    private static func apply(_ fix: Fix) async -> Bool {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        guard let copy = PHAsset.fetchAssets(withLocalIdentifiers: [fix.copyID], options: options).firstObject,
              copy.canPerform(.properties)
        else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: copy)
                if let date = fix.creationDate { request.creationDate = date }
                if let location = fix.location { request.location = location }
                if fix.favorite { request.isFavorite = true }
            }
            return true
        } catch {
            shrinkLog.error("Couldn't repair a shrunk copy: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
