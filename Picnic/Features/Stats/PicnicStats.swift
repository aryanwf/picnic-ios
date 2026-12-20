import Foundation
import Photos
import SwiftData

/// Photos sorted on one day.
struct DayCount: Identifiable, Hashable {
    let day: Date
    let count: Int
    var id: Date { day }
}

/// Progress numbers derived from SwiftData (decisions, sessions, cleanups, baskets).
/// Drives the Today header, the Me tab, Stats, the Garden and achievements.
struct PicnicStats: Equatable {
    var sortedCount = 0
    var keptCount = 0
    var archivedCount = 0
    var laterCount = 0
    var favoriteCount = 0
    var screenshotsArchived = 0
    var bytesFreed: Int64 = 0
    var archivedBytes: Int64 = 0
    var cleanupCount = 0
    var sessionCount = 0
    var completedBaskets = 0
    var todaySorted = 0
    var currentStreak = 0
    var longestStreak = 0
    /// Distinct capture years among sorted photos ("Decade Diver").
    var yearsTouched = 0
    var fullySortedMonths = 0
    var unlockedAchievements = 0
    /// Start of day -> photos sorted that day.
    var sortedPerDay: [Date: Int] = [:]
    /// Start of day -> sessions started that day.
    var sessionsPerDay: [Date: Int] = [:]

    static let empty = PicnicStats()

    /// Kept share of keep + archive decisions (0...1).
    var keepRatio: Double {
        let total = keptCount + archivedCount
        return total == 0 ? 0 : Double(keptCount) / Double(total)
    }

    /// Sorting sessions started today.
    var todaySessions = 0

    /// Today counts toward the streak (something sorted, or a session with sorting).
    var isActiveToday: Bool { todaySorted > 0 || todaySessions > 0 }

    /// Photos sorted in the last 7 days, today included.
    var sortedLastSevenDays: Int {
        dailySeries(days: 7).reduce(0) { $0 + $1.count }
    }

    /// The last `days` days (oldest first), including days with nothing sorted.
    func dailySeries(days: Int, now: Date = Date(), calendar: Calendar = .current) -> [DayCount] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(1, days)).reversed().compactMap { offset -> DayCount? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let start = calendar.startOfDay(for: day)
            return DayCount(day: start, count: sortedPerDay[start] ?? 0)
        }
    }

    /// The date stats were last reset (records and sessions before it are ignored).
    static var resetDate: Date? {
        let raw = UserDefaults.standard.double(forKey: AppSettings.Key.statsResetAt)
        return raw > 0 ? Date(timeIntervalSinceReferenceDate: raw) : nil
    }

    static func compute(
        records: [AssetRecord],
        sessions: [SortSession],
        cleanups: [CleanupEvent],
        baskets: [DayBasket],
        unlockedAchievements: Int = 0,
        fullySortedMonths: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> PicnicStats {
        var stats = PicnicStats()
        let since = resetDate ?? .distantPast
        let today = calendar.startOfDay(for: now)
        let screenshotRaw = Int(PHAssetMediaSubtype.photoScreenshot.rawValue)
        var years = Set<Int>()
        var archivedRecords = 0

        for record in records {
            if record.isFavorite { stats.favoriteCount += 1 }
            let decision = record.decision
            guard decision != .undecided else { continue }
            if decision == .archived {
                stats.archivedBytes += record.byteSize
            }
            if let decidedAt = record.decidedAt, decidedAt < since { continue }

            stats.sortedCount += 1
            switch decision {
            case .kept: stats.keptCount += 1
            case .archived:
                archivedRecords += 1
                if record.subtypes & screenshotRaw != 0 { stats.screenshotsArchived += 1 }
            case .later: stats.laterCount += 1
            case .undecided: break
            }
            if let created = record.creationDate {
                years.insert(calendar.component(.year, from: created))
            }
            if let decidedAt = record.decidedAt {
                let day = calendar.startOfDay(for: decidedAt)
                stats.sortedPerDay[day, default: 0] += 1
            }
        }

        let validCleanups = cleanups.filter { $0.date >= since }
        stats.cleanupCount = validCleanups.count
        stats.bytesFreed = validCleanups.reduce(Int64(0)) { $0 + $1.bytesFreed }
        // Cleanups may or may not remove the deleted records, so take the larger count as the archive total.
        let cleanedAssets = validCleanups.reduce(0) { $0 + $1.assetCount }
        stats.archivedCount = max(archivedRecords, cleanedAssets)
        stats.sortedCount += max(0, stats.archivedCount - archivedRecords)

        let validSessions = sessions.filter { $0.startedAt >= since }
        stats.sessionCount = validSessions.filter { $0.sortedCount > 0 }.count
        for session in validSessions where session.sortedCount > 0 {
            let day = calendar.startOfDay(for: session.startedAt)
            stats.sessionsPerDay[day, default: 0] += 1
        }

        stats.completedBaskets = baskets.filter { $0.completed && $0.day >= calendar.startOfDay(for: since) }.count
        stats.todaySorted = stats.sortedPerDay[today] ?? 0
        stats.todaySessions = stats.sessionsPerDay[today] ?? 0
        stats.yearsTouched = years.count
        stats.fullySortedMonths = fullySortedMonths
        stats.unlockedAchievements = unlockedAchievements

        let activeDays = Set(stats.sortedPerDay.keys).union(stats.sessionsPerDay.keys)
        let streakRuns = PicnicStats.streaks(activeDays: activeDays, today: today, calendar: calendar)
        stats.currentStreak = streakRuns.current
        stats.longestStreak = max(streakRuns.longest, streakRuns.current)
        return stats
    }

    /// Fetches everything it needs from `context`.
    @MainActor
    static func load(
        from context: ModelContext,
        fullySortedMonths: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> PicnicStats {
        let undecided = Decision.undecided.rawValue
        let records = (try? context.fetch(FetchDescriptor<AssetRecord>(
            predicate: #Predicate<AssetRecord> { $0.decisionRaw != undecided || $0.isFavorite }
        ))) ?? []
        let sessions = (try? context.fetch(FetchDescriptor<SortSession>())) ?? []
        let cleanups = (try? context.fetch(FetchDescriptor<CleanupEvent>())) ?? []
        let baskets = (try? context.fetch(FetchDescriptor<DayBasket>())) ?? []
        let achievements = (try? context.fetch(FetchDescriptor<Achievement>())) ?? []
        return compute(
            records: records,
            sessions: sessions,
            cleanups: cleanups,
            baskets: baskets,
            unlockedAchievements: AchievementCatalog.unlockedCount(in: achievements),
            fullySortedMonths: fullySortedMonths,
            now: now,
            calendar: calendar
        )
    }

    /// Current streak (ending today, or yesterday if today has no activity yet) and the longest run.
    static func streaks(activeDays: Set<Date>, today: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        var current = 0
        var cursor = calendar.startOfDay(for: today)
        if !activeDays.contains(cursor), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = calendar.startOfDay(for: yesterday)
        }
        while activeDays.contains(cursor) {
            current += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: previous)
        }

        var longest = 0
        var run = 0
        var last: Date?
        for day in activeDays.sorted() {
            if let last, let next = calendar.date(byAdding: .day, value: 1, to: last),
               calendar.isDate(next, inSameDayAs: day) {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            last = day
        }
        return (current, longest)
    }
}

extension ModelContext {
    /// Mirrors the streak derived by `PicnicStats` (the single source of truth) into `UserPrefs`,
    /// so anything reading the cached values (intents, widgets) agrees with Today, Me and the summary.
    func syncStreak(with stats: PicnicStats) {
        let prefs = userPrefs()
        if prefs.streakCount != stats.currentStreak {
            prefs.streakCount = stats.currentStreak
        }
        if prefs.longestStreak != stats.longestStreak {
            prefs.longestStreak = stats.longestStreak
        }
    }
}
