import Foundation
import SwiftData

/// What happened in one swipe session. Built by the swiper and shown by `SessionSummaryView`.
struct SessionSummaryStats: Equatable {
    var deckTitle: String
    var kept: Int
    var archived: Int
    var later: Int
    var favorited: Int
    var bytesMarked: Int64
    var streak: Int
    var streakBumped: Bool
    /// True when the whole deck was sorted (not exited early).
    var deckFinished: Bool

    var sorted: Int { kept + archived + later }

    static let preview = SessionSummaryStats(
        deckTitle: "July 2021",
        kept: 42,
        archived: 17,
        later: 3,
        favorited: 5,
        bytesMarked: 1_340_000_000,
        streak: 6,
        streakBumped: true,
        deckFinished: true
    )
}

/// The session summary's view of the daily streak.
///
/// The streak itself is always derived by `PicnicStats` from decisions and sessions (the same numbers
/// Today, Me and Stats show). `UserPrefs.lastActiveDay` only remembers the last day the summary
/// celebrated, so the "+1" appears once per day.
enum SessionStreak {
    struct Result: Equatable {
        let count: Int
        let bumped: Bool
    }

    /// Call after the session is saved. Returns the derived streak, and `bumped` on the first sorting session of the day.
    @MainActor
    static func bump(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) -> Result {
        let stats = PicnicStats.load(from: context, now: now, calendar: calendar)
        context.syncStreak(with: stats)
        guard stats.isActiveToday else {
            return Result(count: stats.currentStreak, bumped: false)
        }
        let prefs = context.userPrefs()
        let today = calendar.startOfDay(for: now)
        let alreadyCelebrated = prefs.lastActiveDay.map { calendar.isDate($0, inSameDayAs: today) } ?? false
        prefs.lastActiveDay = today
        return Result(count: stats.currentStreak, bumped: !alreadyCelebrated)
    }

    /// The current derived streak without marking anything.
    @MainActor
    static func current(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) -> Int {
        PicnicStats.load(from: context, now: now, calendar: calendar).currentStreak
    }
}
