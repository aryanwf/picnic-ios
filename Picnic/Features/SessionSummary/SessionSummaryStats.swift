import Foundation

/// What happened in one swipe session. Built by the swiper and shown by `SessionSummaryView`.
struct SessionSummaryStats: Equatable {
    var deckTitle: String
    var kept: Int
    var archived: Int
    var later: Int
    var favorited: Int
    var bytesMarked: Int64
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
        deckFinished: true
    )
}
