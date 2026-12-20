import Foundation
import Photos
import SwiftData

/// The one rule for which photos a swipe deck still shows. The swiper builds its decks with it and the
/// Picnic Basket counts what is left with it, so the two can never disagree.
///
/// - Kept and archived photos are done for good.
/// - "Later" photos are done for the day they were deferred and come back on a later day.
/// - Everything else is still to sort, including photos that were only favorited or added to an album.
/// - Photos that are no longer in the library (deleted, emptied from the Archive, hidden) are never shown:
///   `PhotoLibraryService.fetchAssets(withIDs:)` drops them.
enum DeckEligibility {
    /// True if a photo with this decision is done for now and should not be dealt again.
    static func isHandled(_ decision: Decision, decidedAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        switch decision {
        case .kept, .archived:
            return true
        case .later:
            guard let decidedAt else { return false }
            return calendar.isDate(decidedAt, inSameDayAs: now)
        case .undecided:
            return false
        }
    }

    /// IDs of the records that are handled right now.
    static func handledIDs(in records: [AssetRecord], now: Date = Date(), calendar: Calendar = .current) -> Set<String> {
        var ids = Set<String>()
        for record in records where isHandled(record.decision, decidedAt: record.decidedAt, now: now, calendar: calendar) {
            ids.insert(record.assetID)
        }
        return ids
    }

    /// The photos a deck deals, in order: each one once, skipping the handled ones.
    static func eligible(_ assets: [PHAsset], handled: Set<String>) -> [PHAsset] {
        var seen = Set<String>()
        return assets.filter { asset in
            let id = asset.localIdentifier
            return !handled.contains(id) && seen.insert(id).inserted
        }
    }

    /// The same rule for plain IDs. `available` is the set of IDs still in the library (nil if not known yet).
    static func eligibleIDs(_ ids: [String], available: Set<String>?, handled: Set<String>) -> [String] {
        var seen = Set<String>()
        return ids.filter { id in
            (available?.contains(id) ?? true) && !handled.contains(id) && seen.insert(id).inserted
        }
    }
}

extension ModelContext {
    /// IDs the swiper skips right now (see `DeckEligibility`).
    func handledAssetIDs(now: Date = Date()) -> Set<String> {
        let undecided = Decision.undecided.rawValue
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.decisionRaw != undecided })
        return DeckEligibility.handledIDs(in: (try? fetch(descriptor)) ?? [], now: now)
    }
}
