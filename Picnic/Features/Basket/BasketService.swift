import Foundation
import Photos
import SwiftData

/// Picks the daily "Picnic Basket": about 20 undecided photos mixing On This Day, one random month,
/// screenshots and a few random memories. The same day always gives the same mix.
enum BasketComposer {
    static let size = 20

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// Walks PhotoKit, so call it off the main thread.
    static func compose(photos: PhotoLibraryService, excluding decided: Set<String>, day: Date) -> [String] {
        let calendar = Calendar.current
        let dayNumber = Int(calendar.startOfDay(for: day).timeIntervalSince1970 / 86_400)
        var rng = SeededGenerator(seed: UInt64(truncatingIfNeeded: dayNumber &* 2_654_435_761))
        var picked: [String] = []
        var seen = Set<String>()

        func take(_ assets: [PHAsset], max count: Int) {
            var added = 0
            for asset in assets.shuffled(using: &rng) {
                guard added < count, picked.count < size else { break }
                let id = asset.localIdentifier
                guard !decided.contains(id), !seen.contains(id) else { continue }
                picked.append(id)
                seen.insert(id)
                added += 1
            }
        }

        // 1. On this day in earlier years.
        take(photos.fetchOnThisDay(day), max: 6)

        // 2. Screenshots, oldest first (the newest ones may still be useful).
        let screenshots = photos.fetchScreenshots()
        take(Array(screenshots.suffix(60)), max: 5)

        // 3. A random month with enough undecided photos.
        let all = photos.fetchAllAssets()
        if all.count > 0 {
            for _ in 0..<6 {
                let index = Int.random(in: 0..<all.count, using: &rng)
                guard let date = all.object(at: index).creationDate else { continue }
                let pool = photos.fetchAssets(in: YearMonth(date: date, calendar: calendar))
                    .filter { !decided.contains($0.localIdentifier) && !seen.contains($0.localIdentifier) }
                if pool.count >= 3 {
                    take(pool, max: 7)
                    break
                }
            }
        }

        // 4. Fill with random memories.
        if picked.count < size {
            take(photos.fetchShuffle(seed: dayNumber, limit: 200), max: size - picked.count)
        }

        return picked.shuffled(using: &rng)
    }
}

/// Persists one `DayBasket` per day and turns it into a deck.
@MainActor
enum BasketService {
    static func todaysBasket(in context: ModelContext, now: Date = Date()) -> DayBasket? {
        let start = Calendar.current.startOfDay(for: now)
        var descriptor = FetchDescriptor<DayBasket>(predicate: #Predicate<DayBasket> { $0.day == start })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Returns today's basket, building and saving it first if needed. Nil without photo access or with an empty library.
    static func ensureTodaysBasket(context: ModelContext, photos: PhotoLibraryService) async -> DayBasket? {
        if let existing = todaysBasket(in: context) { return existing }
        guard photos.authorization.canRead else { return nil }
        let decided = context.decidedAssetIDs()
        let day = Date()
        let ids = await Task.detached(priority: .userInitiated) {
            BasketComposer.compose(photos: photos, excluding: decided, day: day)
        }.value
        if let existing = todaysBasket(in: context) { return existing }
        guard !ids.isEmpty else { return nil }
        let basket = DayBasket(day: day, assetIDs: ids)
        context.insert(basket)
        try? context.save()
        return basket
    }

    /// IDs of the basket's photos that are still in the library, using the same fetch as the swiper's deck.
    /// Touches PhotoKit, so call it off the main thread.
    nonisolated static func availableIDs(in assetIDs: [String], photos: PhotoLibraryService) -> Set<String> {
        Set(photos.fetchAssets(withIDs: assetIDs).map(\.localIdentifier))
    }

    static func loadAvailableIDs(in basket: DayBasket, photos: PhotoLibraryService) async -> Set<String> {
        let ids = basket.assetIDs
        return await Task.detached(priority: .userInitiated) { availableIDs(in: ids, photos: photos) }.value
    }

    /// The deck for the basket's photos that are still to sort. It deals exactly `progress.remainingIDs`.
    static func deck(for basket: DayBasket, progress: BasketProgress) -> DeckSource {
        .assets(
            kind: .basket,
            title: "Picnic Basket",
            ref: "basket-\(BasketComposer.dayKey(basket.day))",
            assetIDs: progress.remainingIDs
        )
    }

    /// Marks the basket complete once nothing is left in it. Once finished it stays finished, so restoring a photo
    /// from the Archive later doesn't take the day's basket away from the stats.
    static func updateCompletion(of basket: DayBasket, progress: BasketProgress, context: ModelContext) {
        if progress.isFinished && !basket.completed {
            basket.completed = true
            try? context.save()
        }
    }
}

/// How far along a day's basket is. "Remaining" uses `DeckEligibility`, the swiper's own rule: photos that
/// are still in the library and not handled yet. Later counts as handled for the day, and photos that left
/// the library (deleted, emptied from the Archive) count as done because no deck can ever show them.
struct BasketProgress: Equatable {
    /// Distinct photos in the basket.
    let total: Int
    /// The photos still to sort, in basket order. This is exactly what the basket deck deals.
    let remainingIDs: [String]
    let kept: Int
    let archived: Int
    let later: Int
    /// Photos no longer in the library.
    let removed: Int
    /// Space the basket's archived photos take (freed when the Archive is emptied).
    let archivedBytes: Int64

    var remaining: Int { remainingIDs.count }
    var done: Int { total - remaining }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var isFinished: Bool { total > 0 && remaining == 0 }

    /// - Parameters:
    ///   - available: IDs still in the library (`BasketService.availableIDs`), or nil while that is loading.
    ///   - records: decided `AssetRecord`s (any decision other than undecided).
    init(basket: DayBasket, available: Set<String>?, records: [AssetRecord], now: Date = Date()) {
        var seen = Set<String>()
        let ids = basket.assetIDs.filter { seen.insert($0).inserted }
        let handled = DeckEligibility.handledIDs(in: records, now: now)
        var decisions: [String: Decision] = [:]
        var archivedBytes: Int64 = 0
        for record in records where seen.contains(record.assetID) {
            decisions[record.assetID] = record.decision
            if record.decision == .archived { archivedBytes += record.byteSize }
        }
        self.archivedBytes = archivedBytes

        total = ids.count
        remainingIDs = DeckEligibility.eligibleIDs(ids, available: available, handled: handled)
        var kept = 0, archived = 0, later = 0, removed = 0
        for id in ids {
            if let available, !available.contains(id) {
                removed += 1
                continue
            }
            guard handled.contains(id) else { continue }
            switch decisions[id] {
            case .some(.kept): kept += 1
            case .some(.archived): archived += 1
            case .some(.later): later += 1
            default: break
            }
        }
        self.kept = kept
        self.archived = archived
        self.later = later
        self.removed = removed
    }

    /// "1 photo" / "12 photos".
    static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }
}
