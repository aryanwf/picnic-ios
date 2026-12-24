import Foundation
import SwiftData

// PhotoKit is the source of truth for media. SwiftData stores decisions, analysis caches and gamification.
// Asset keys are `PHAsset.localIdentifier`.
// Enums are stored as raw strings (`…Raw`) so they work in `#Predicate`. Use the typed computed properties in code.

/// Per-asset decision + analysis cache.
@Model
final class AssetRecord {
    /// `PHAsset.localIdentifier`
    @Attribute(.unique) var assetID: String
    var creationDate: Date?
    /// `PHAssetMediaType.rawValue`
    var mediaType: Int
    /// `PHAssetMediaSubtype.rawValue`
    var subtypes: Int
    /// Sum of `PHAssetResource` file sizes (0 = unknown).
    var byteSize: Int64
    var latitude: Double?
    var longitude: Double?

    /// Raw `Decision`. Filter with `#Predicate { $0.decisionRaw == "archived" }`.
    var decisionRaw: String
    var decidedAt: Date?
    var isFavorite: Bool

    // Analysis cache (spec N1/N2/N3)
    var analyzedVersion: Int
    var blurScore: Double?
    var aestheticScore: Double?
    var isUtility: Bool?
    /// Vision classification labels (confidence > 0.3).
    var labels: [String]
    var ocrText: String?
    /// `VNFeaturePrintObservation` as an L2-normalized Float32 vector (see `FeatureVector`).
    @Attribute(.externalStorage) var featurePrint: Data?

    // Smart analysis extras (Core/Analysis). All optional so the store migrates lightweight.
    /// Confidences matching `labels` index by index.
    var labelConfidences: [Double]?
    /// Average luminance 0...1 (CIAreaAverage).
    var luminance: Double?
    /// Grayscale standard deviation 0...255 (uniform frames are low).
    var contrast: Double?
    /// Looks like a receipt or document (OCR text density + labels).
    var isDocument: Bool?
    var faceCount: Int?
    /// Best `VNDetectFaceCaptureQualityRequest` score among the faces (0...1).
    var faceQuality: Double?
    /// `AnalysisEngine.faceVersion` the faces were computed with (nil = never).
    var faceAnalyzedVersion: Int?
    /// Set on a smaller copy saved by Video Shrink: the `localIdentifier` of the video it was made from
    /// ("" when that original is unknown). nil for every other asset. Optional so the store migrates lightweight.
    var shrunkFromAssetID: String?
    /// Set on a shrink copy: the original's size minus the copy's size when it was made. nil for every other asset
    /// and for copies made before this was tracked. Optional so the store migrates lightweight.
    var shrinkSavedBytes: Int64?
    /// Set on a copy saved by "Keep only edits" (Features/Flatten): the `localIdentifier` of the edited photo it
    /// was rendered from. nil for every other asset. Optional so the store migrates lightweight.
    var flattenedFromAssetID: String?
    /// Set on a "Keep only edits" copy: roughly what replacing the original saved, when it was made.
    /// Optional so the store migrates lightweight.
    var flattenSavedBytes: Int64?

    var similarGroup: SimilarGroup?
    var trip: Trip?
    @Relationship(deleteRule: .cascade, inverse: \FaceObservationRecord.asset)
    var faces: [FaceObservationRecord]

    init(
        assetID: String,
        creationDate: Date? = nil,
        mediaType: Int = 0,
        subtypes: Int = 0,
        byteSize: Int64 = 0,
        latitude: Double? = nil,
        longitude: Double? = nil,
        decision: Decision = .undecided,
        isFavorite: Bool = false
    ) {
        self.assetID = assetID
        self.creationDate = creationDate
        self.mediaType = mediaType
        self.subtypes = subtypes
        self.byteSize = byteSize
        self.latitude = latitude
        self.longitude = longitude
        self.decisionRaw = decision.rawValue
        self.decidedAt = nil
        self.isFavorite = isFavorite
        self.analyzedVersion = 0
        self.labels = []
        self.faces = []
    }

    var decision: Decision {
        get { Decision(rawValue: decisionRaw) ?? .undecided }
        set {
            decisionRaw = newValue.rawValue
            decidedAt = newValue == .undecided ? nil : Date()
        }
    }
}

/// A cluster of similar shots / bursts (Compare, spec N2).
@Model
final class SimilarGroup {
    var id: UUID
    var bestAssetID: String?
    @Relationship(inverse: \AssetRecord.similarGroup)
    var members: [AssetRecord]
    var resolved: Bool
    var createdAt: Date?

    init(id: UUID = UUID(), bestAssetID: String? = nil) {
        self.id = id
        self.bestAssetID = bestAssetID
        self.members = []
        self.resolved = false
    }
}

/// A detected trip (Memory Map, spec N4).
@Model
final class Trip {
    var id: UUID
    /// "Lisbon, May 2023"
    var title: String
    var startDate: Date
    var endDate: Date
    var centerLat: Double
    var centerLon: Double
    @Relationship(inverse: \AssetRecord.trip)
    var assets: [AssetRecord]

    init(id: UUID = UUID(), title: String, startDate: Date, endDate: Date, centerLat: Double, centerLon: Double) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.centerLat = centerLat
        self.centerLon = centerLon
        self.assets = []
    }
}

/// A face cluster the user can name (People, spec N7).
@Model
final class Person {
    var id: UUID
    var name: String?
    var coverFaceID: UUID?
    @Relationship(deleteRule: .nullify, inverse: \FaceObservationRecord.person)
    var faces: [FaceObservationRecord]

    init(id: UUID = UUID(), name: String? = nil) {
        self.id = id
        self.name = name
        self.faces = []
    }
}

@Model
final class FaceObservationRecord {
    var id: UUID
    /// Normalized x, y, w, h.
    var boundingBox: [Double]
    @Attribute(.externalStorage) var featurePrint: Data
    /// `VNDetectFaceCaptureQualityRequest` score (0...1).
    var quality: Double?
    var asset: AssetRecord?
    var person: Person?

    init(id: UUID = UUID(), boundingBox: [Double], featurePrint: Data) {
        self.id = id
        self.boundingBox = boundingBox
        self.featurePrint = featurePrint
    }
}

/// One swipe session (spec's `Session`, renamed to avoid clashing with other `Session` types).
@Model
final class SortSession {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var deckKindRaw: String
    /// Month "2021-07", album id, search query, trip id… (`DeckSource.ref`)
    var deckRef: String?
    var deckTitle: String
    var keptCount: Int
    var archivedCount: Int
    var favoritedCount: Int
    var laterCount: Int
    var bytesMarked: Int64

    init(id: UUID = UUID(), startedAt: Date = Date(), deckKind: DeckKind, deckRef: String? = nil, deckTitle: String = "") {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = nil
        self.deckKindRaw = deckKind.rawValue
        self.deckRef = deckRef
        self.deckTitle = deckTitle
        self.keptCount = 0
        self.archivedCount = 0
        self.favoritedCount = 0
        self.laterCount = 0
        self.bytesMarked = 0
    }

    convenience init(source: DeckSource) {
        self.init(deckKind: source.kind, deckRef: source.ref, deckTitle: source.title)
    }

    var deckKind: DeckKind {
        get { DeckKind(rawValue: deckKindRaw) ?? .custom }
        set { deckKindRaw = newValue.rawValue }
    }

    var sortedCount: Int { keptCount + archivedCount + laterCount }
}

/// One successful "Empty archive".
@Model
final class CleanupEvent {
    var date: Date
    var assetCount: Int
    var bytesFreed: Int64

    init(date: Date = Date(), assetCount: Int, bytesFreed: Int64) {
        self.date = date
        self.assetCount = assetCount
        self.bytesFreed = bytesFreed
    }
}

/// The daily "Picnic Basket" (spec N5).
@Model
final class DayBasket {
    /// Start of day.
    @Attribute(.unique) var day: Date
    var assetIDs: [String]
    var completed: Bool

    init(day: Date, assetIDs: [String]) {
        self.day = Calendar.current.startOfDay(for: day)
        self.assetIDs = assetIDs
        self.completed = false
    }
}

/// Achievement progress (spec N9). `key` such as "screenshot_slayer".
@Model
final class Achievement {
    @Attribute(.unique) var key: String
    var unlockedAt: Date?
    /// 0...1
    var progress: Double

    init(key: String, progress: Double = 0) {
        self.key = key
        self.unlockedAt = nil
        self.progress = progress
    }

    var isUnlocked: Bool { unlockedAt != nil }
}

/// Singleton for progress-type preferences. Get it with `modelContext.userPrefs()`.
/// Toggles such as haptics, gentle mode and appearance live in `AppSettings` (UserDefaults).
@Model
final class UserPrefs {
    var reminderHour: Int?
    var reminderMinute: Int?
    /// Inferred home location (trip detection).
    var homeLatitude: Double?
    var homeLongitude: Double?
    // deprecated: streaks removed. Unused, but kept as stored attributes so existing stores open
    // with the same schema and need no migration. Don't read or write them.
    var streakCount: Int
    var longestStreak: Int
    var lastActiveDay: Date?

    init() {
        self.streakCount = 0
        self.longestStreak = 0
    }

    var reminderTime: DateComponents? {
        get {
            guard let reminderHour, let reminderMinute else { return nil }
            return DateComponents(hour: reminderHour, minute: reminderMinute)
        }
        set {
            reminderHour = newValue?.hour
            reminderMinute = newValue?.minute
        }
    }
}
