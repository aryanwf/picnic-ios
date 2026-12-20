import Foundation

/// Describes where a swipe deck's photos come from. Present a deck with `appState.openDeck(_:)`.
/// `PhotoLibraryService.fetchAssets(for:)` turns a source into an ordered `[PHAsset]`.
enum DeckSource: Hashable, Codable, Identifiable {
    case month(YearMonth)
    /// Photos taken on this calendar day in previous years.
    case onThisDay(Date)
    /// Random memories. The seed keeps the order stable for a session.
    case shuffle(seed: Int)
    case screenshots
    case album(id: String, title: String)
    /// A precomputed list of asset IDs (smart stacks, search results, trips, people, the daily basket…).
    case assets(kind: DeckKind, title: String, ref: String?, assetIDs: [String])

    var id: String {
        switch self {
        case .month(let ym): return "month:\(ym.key)"
        case .onThisDay(let date): return "onThisDay:\(Self.dayKey(date))"
        case .shuffle(let seed): return "shuffle:\(seed)"
        case .screenshots: return "screenshots"
        case .album(let id, _): return "album:\(id)"
        case .assets(let kind, _, let ref, let ids): return "\(kind.rawValue):\(ref ?? String(ids.hashValue))"
        }
    }

    var kind: DeckKind {
        switch self {
        case .month: return .month
        case .onThisDay: return .onThisDay
        case .shuffle: return .shuffle
        case .screenshots: return .screenshots
        case .album: return .album
        case .assets(let kind, _, _, _): return kind
        }
    }

    /// Stored as `SortSession.deckRef`.
    var ref: String? {
        switch self {
        case .month(let ym): return ym.key
        case .onThisDay(let date): return Self.dayKey(date)
        case .shuffle(let seed): return String(seed)
        case .screenshots: return nil
        case .album(let id, _): return id
        case .assets(_, _, let ref, _): return ref
        }
    }

    var title: String {
        switch self {
        case .month(let ym): return ym.title
        case .onThisDay: return "On This Day"
        case .shuffle: return "Shuffle"
        case .screenshots: return "Screenshots"
        case .album(_, let title): return title
        case .assets(_, let title, _, _): return title
        }
    }

    static func randomShuffle() -> DeckSource { .shuffle(seed: Int.random(in: 1...Int(Int32.max))) }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", c.month ?? 1, c.day ?? 1)
    }
}
