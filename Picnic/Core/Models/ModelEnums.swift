import Foundation

/// What the user decided for an asset.
enum Decision: String, Codable, CaseIterable {
    case undecided, kept, archived, later
}

/// The kind of source a swipe deck was built from.
enum DeckKind: String, Codable, CaseIterable {
    case month, onThisDay, shuffle, screenshots, album, smartStack, search, trip, person, basket, custom
}

/// Auto-built cleanup decks (spec N1).
enum SmartStackKind: String, Codable, CaseIterable, Identifiable {
    case blurry, nearDuplicates, oldScreenshots, documents, pocketShots, screenRecordings, largeVideos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blurry: return "Blurry"
        case .nearDuplicates: return "Near-duplicates"
        case .oldScreenshots: return "Old screenshots"
        case .documents: return "Receipts & documents"
        case .pocketShots: return "Pocket shots"
        case .screenRecordings: return "Screen recordings"
        case .largeVideos: return "Giant videos"
        }
    }

    var systemImage: String {
        switch self {
        case .blurry: return "camera.filters"
        case .nearDuplicates: return "square.on.square"
        case .oldScreenshots: return "camera.viewfinder"
        case .documents: return "doc.text"
        case .pocketShots: return "moon.haze"
        case .screenRecordings: return "record.circle"
        case .largeVideos: return "film.stack"
        }
    }
}
