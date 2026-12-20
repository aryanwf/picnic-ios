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

/// Daily streak bookkeeping on the `UserPrefs` singleton.
enum SessionStreak {
    struct Result: Equatable {
        let count: Int
        let bumped: Bool
    }

    /// Marks today as active. The streak grows by one if the last active day was yesterday,
    /// stays the same if it was today, and restarts at 1 otherwise.
    @MainActor
    static func bump(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) -> Result {
        let prefs = context.userPrefs()
        let today = calendar.startOfDay(for: now)

        if let last = prefs.lastActiveDay {
            let lastDay = calendar.startOfDay(for: last)
            if lastDay == today && prefs.streakCount > 0 {
                return Result(count: prefs.streakCount, bumped: false)
            }
            let gap = calendar.dateComponents([.day], from: lastDay, to: today).day ?? 0
            prefs.streakCount = gap == 1 ? prefs.streakCount + 1 : 1
        } else {
            prefs.streakCount = 1
        }
        prefs.lastActiveDay = today
        prefs.longestStreak = max(prefs.longestStreak, prefs.streakCount)
        return Result(count: prefs.streakCount, bumped: true)
    }

    /// The current streak without changing it (0 if it has lapsed).
    @MainActor
    static func current(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) -> Int {
        let prefs = context.userPrefs()
        guard let last = prefs.lastActiveDay else { return 0 }
        let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
        return gap <= 1 ? prefs.streakCount : 0
    }
}
