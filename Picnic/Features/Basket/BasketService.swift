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

    static func remainingIDs(in basket: DayBasket, decided: Set<String>) -> [String] {
        basket.assetIDs.filter { !decided.contains($0) }
    }

    /// The deck for the basket's undecided photos (or all of them if everything is sorted).
    static func deck(for basket: DayBasket, decided: Set<String>) -> DeckSource {
        let remaining = remainingIDs(in: basket, decided: decided)
        return .assets(
            kind: .basket,
            title: "Picnic Basket",
            ref: "basket-\(BasketComposer.dayKey(basket.day))",
            assetIDs: remaining.isEmpty ? basket.assetIDs : remaining
        )
    }

    /// Marks the basket complete once every photo in it is decided.
    static func updateCompletion(of basket: DayBasket, decided: Set<String>, context: ModelContext) {
        let done = !basket.assetIDs.isEmpty && remainingIDs(in: basket, decided: decided).isEmpty
        if done != basket.completed {
            basket.completed = done
            try? context.save()
        }
    }
}
