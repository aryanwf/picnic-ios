import CoreLocation
import Foundation
import Photos
import SwiftData

/// One-time fix for copies shrunk before they were recorded: they sat unsorted in Explore, decks and the basket.
///
/// The signal is the file name. The exporter has always written `Picnic-Shrink-<UUID>.mov` and saved it with
/// `creationRequestForAssetFromVideo(atFileURL:)`, which keeps that name as the asset's original filename,
/// so only Picnic's copies match. Undecided copies become kept; a decision the user made since is left alone.
/// The original is found by the identical creation date (and location) the copy was saved with, only for the link.
@MainActor
enum ShrunkCopyBackfill {
    static let doneKey = "picnic.shrunkCopyBackfill.v1"

    private struct Match: Sendable {
        let copyID: String
        let originalID: String?
    }

    static func runIfNeeded(photos: PhotoLibraryService, context: ModelContext) async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey), photos.authorization.canRead else { return }
        // With limited access only part of the library is visible, so run again once access is full.
        let isComplete = photos.authorization == .authorized

        let matches = await Task.detached(priority: .utility) { findCopies() }.value
        if Task.isCancelled { return }

        if !matches.isEmpty {
            let copies = PHAsset.fetchAssets(withLocalIdentifiers: matches.map(\.copyID), options: nil)
            var assets: [String: PHAsset] = [:]
            copies.enumerateObjects { asset, _, _ in assets[asset.localIdentifier] = asset }
            for match in matches {
                guard let asset = assets[match.copyID] else { continue }
                let record = context.upsertAssetRecord(for: asset)
                if record.decision == .undecided {
                    record.decision = .kept
                }
                if record.shrunkFromAssetID == nil {
                    record.shrunkFromAssetID = match.originalID ?? ""
                }
            }
            do {
                try context.save()
            } catch {
                return
            }
        }
        if isComplete {
            defaults.set(true, forKey: doneKey)
        }
    }

    private nonisolated static func findCopies() -> [Match] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        let videos = PHAsset.fetchAssets(with: options)
        var copies: [PHAsset] = []
        var othersByDate: [Date: [PHAsset]] = [:]
        videos.enumerateObjects { asset, _, _ in
            if ShrunkCopy.hasShrinkFilename(PHAssetResource.assetResources(for: asset)) {
                copies.append(asset)
            } else if let date = asset.creationDate {
                othersByDate[date, default: []].append(asset)
            }
        }
        return copies.map { copy in
            let candidates = copy.creationDate.flatMap { othersByDate[$0] } ?? []
            let original = candidates.first { sameLocation($0.location, copy.location) }
            return Match(copyID: copy.localIdentifier, originalID: original?.localIdentifier)
        }
    }

    private nonisolated static func sameLocation(_ a: CLLocation?, _ b: CLLocation?) -> Bool {
        switch (a, b) {
        case (nil, nil):
            return true
        case let (a?, b?):
            return a.distance(from: b) < 1
        default:
            return false
        }
    }
}
