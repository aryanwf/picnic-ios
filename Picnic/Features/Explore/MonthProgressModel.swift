import Foundation
import Observation
import Photos

/// "% sorted" for one calendar month.
struct MonthProgress: Identifiable, Hashable {
    let month: YearMonth
    let total: Int
    let sorted: Int

    var id: String { month.key }

    var fraction: Double {
        total == 0 ? 0 : min(1, Double(sorted) / Double(total))
    }

    var isComplete: Bool { total > 0 && sorted >= total }
    var isStarted: Bool { sorted > 0 }
    var remaining: Int { max(0, total - sorted) }
}

/// Months of one year, newest month first.
struct YearProgress: Identifiable, Hashable {
    let year: Int
    let months: [MonthProgress]

    var id: Int { year }
    var total: Int { months.reduce(0) { $0 + $1.total } }
    var sorted: Int { months.reduce(0) { $0 + $1.sorted } }
    var fraction: Double { total == 0 ? 0 : min(1, Double(sorted) / Double(total)) }
}

/// Per-month sort progress, computed off the main thread by walking the library once and cached
/// until the photo library or the number of decisions changes. Shared by Today, Explore and the Garden.
@MainActor
@Observable
final class MonthProgressModel {
    static let shared = MonthProgressModel()

    /// Newest month first.
    private(set) var months: [MonthProgress] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    @ObservationIgnored private var cacheKey: String?

    var years: [YearProgress] {
        let grouped = Dictionary(grouping: months) { $0.month.year }
        return grouped
            .map { YearProgress(year: $0.key, months: $0.value.sorted { $0.month > $1.month }) }
            .sorted { $0.year > $1.year }
    }

    var fullySortedMonthCount: Int { months.filter(\.isComplete).count }

    var totalAssets: Int { months.reduce(0) { $0 + $1.total } }
    var totalSorted: Int { months.reduce(0) { $0 + $1.sorted } }

    func progress(for month: YearMonth) -> MonthProgress? {
        months.first { $0.month == month }
    }

    /// The newest month that is started but not finished (for "continue where you left off").
    var inProgressMonth: MonthProgress? {
        months.first { $0.isStarted && !$0.isComplete }
    }

    /// Recomputes when the library or the decided set changed. Pass `force` to skip the cache.
    func refresh(photos: PhotoLibraryService, decided: Set<String>, force: Bool = false) async {
        guard photos.authorization.canRead else {
            months = []
            hasLoaded = true
            cacheKey = nil
            return
        }
        // The set's hash too, so a change that keeps the count (one ID swapped for another) still recomputes.
        let key = "\(photos.changeToken)|\(decided.count)|\(decided.hashValue)|\(photos.authorization == .limited)"
        if !force, hasLoaded, key == cacheKey { return }
        cacheKey = key
        isLoading = true
        let result = await Task.detached(priority: .utility) {
            MonthProgressModel.compute(photos: photos, decided: decided)
        }.value
        months = result
        isLoading = false
        hasLoaded = true
    }

    nonisolated static func compute(photos: PhotoLibraryService, decided: Set<String>) -> [MonthProgress] {
        var totals: [YearMonth: Int] = [:]
        var sorted: [YearMonth: Int] = [:]
        let calendar = Calendar.current
        photos.fetchAllAssets().enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            let month = YearMonth(date: date, calendar: calendar)
            totals[month, default: 0] += 1
            if decided.contains(asset.localIdentifier) {
                sorted[month, default: 0] += 1
            }
        }
        return totals
            .map { MonthProgress(month: $0.key, total: $0.value, sorted: sorted[$0.key] ?? 0) }
            .sorted { $0.month > $1.month }
    }
}
