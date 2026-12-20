import Foundation
import Photos
import SwiftData

/// Builds the app's SwiftData container. When you add a model, add it to `models`.
enum PicnicStore {
    static let models: [any PersistentModel.Type] = [
        AssetRecord.self,
        SimilarGroup.self,
        Trip.self,
        Person.self,
        FaceObservationRecord.self,
        SortSession.self,
        CleanupEvent.self,
        DayBasket.self,
        Achievement.self,
        UserPrefs.self
    ]

    static var schema: Schema { Schema(models) }

    /// The app's one on-disk container, shared by the UI and App Intents so they never open the store twice.
    static let shared: ModelContainer = makeContainer()

    /// The on-disk container. Falls back to an in-memory store if the on-disk one cannot be opened, so the app never crash-loops.
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            print("PicnicStore: failed to open store (\(error)). Falling back to in-memory.")
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                return try ModelContainer(for: schema, configurations: [memory])
            } catch {
                fatalError("PicnicStore: cannot create in-memory store: \(error)")
            }
        }
    }

    /// In-memory container for SwiftUI previews.
    @MainActor
    static let preview: ModelContainer = makeContainer(inMemory: true)
}

// MARK: - Common queries

extension ModelContext {
    /// The record for an asset ID, if one exists.
    func assetRecord(id: String) -> AssetRecord? {
        var descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.assetID == id })
        descriptor.fetchLimit = 1
        return (try? fetch(descriptor))?.first
    }

    /// Returns the existing record for `asset`, or inserts a new one filled from PhotoKit metadata.
    /// The byte size is computed lazily: pass `computeSize: true` (it reads `PHAssetResource`s), or pass
    /// `knownByteSize` (for example from `AssetSizeProvider`) to store a size computed elsewhere without the slow read.
    @discardableResult
    func upsertAssetRecord(for asset: PHAsset, computeSize: Bool = false, knownByteSize: Int64? = nil) -> AssetRecord {
        let record: AssetRecord
        if let existing = assetRecord(id: asset.localIdentifier) {
            record = existing
        } else {
            record = AssetRecord(
                assetID: asset.localIdentifier,
                creationDate: asset.creationDate,
                mediaType: asset.mediaType.rawValue,
                subtypes: Int(asset.mediaSubtypes.rawValue),
                latitude: asset.location?.coordinate.latitude,
                longitude: asset.location?.coordinate.longitude,
                isFavorite: asset.isFavorite
            )
            insert(record)
        }
        if let knownByteSize, knownByteSize > 0 {
            record.byteSize = knownByteSize
        } else if computeSize && record.byteSize == 0 {
            record.byteSize = PhotoLibraryService.byteSize(of: asset)
        }
        return record
    }

    /// Records a swipe decision. Archived assets get their byte size computed so archive totals are accurate.
    @discardableResult
    func setDecision(_ decision: Decision, for asset: PHAsset, knownByteSize: Int64? = nil) -> AssetRecord {
        let record = upsertAssetRecord(for: asset, computeSize: decision == .archived, knownByteSize: knownByteSize)
        record.decision = decision
        return record
    }

    func assetRecords(withDecision decision: Decision) -> [AssetRecord] {
        let raw = decision.rawValue
        let descriptor = FetchDescriptor<AssetRecord>(
            predicate: #Predicate<AssetRecord> { $0.decisionRaw == raw },
            sortBy: [SortDescriptor(\.decidedAt, order: .reverse)]
        )
        return (try? fetch(descriptor)) ?? []
    }

    /// IDs of assets already decided (kept/archived/later). Use it to skip them when building decks.
    func decidedAssetIDs() -> Set<String> {
        let undecided = Decision.undecided.rawValue
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.decisionRaw != undecided })
        return Set(((try? fetch(descriptor)) ?? []).map(\.assetID))
    }

    /// Total size of the Archive bin.
    func archivedBytes() -> Int64 {
        assetRecords(withDecision: .archived).reduce(Int64(0)) { $0 + $1.byteSize }
    }

    /// Total space freed by all cleanups.
    func totalBytesFreed() -> Int64 {
        ((try? fetch(FetchDescriptor<CleanupEvent>())) ?? []).reduce(Int64(0)) { $0 + $1.bytesFreed }
    }

    /// The `UserPrefs` singleton (created on first access).
    func userPrefs() -> UserPrefs {
        var descriptor = FetchDescriptor<UserPrefs>()
        descriptor.fetchLimit = 1
        if let existing = (try? fetch(descriptor))?.first {
            return existing
        }
        let prefs = UserPrefs()
        insert(prefs)
        return prefs
    }
}
