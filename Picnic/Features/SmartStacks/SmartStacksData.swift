import Foundation
import Photos
import SwiftData
import SwiftUI

/// The cards on the Smart Stacks hub (spec N1).
enum SmartStackCard: String, CaseIterable, Identifiable {
    case nearDuplicates, blurry, oldScreenshots, documents, pocketShots, hugeVideos, liveBursts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nearDuplicates: return "Near-duplicates"
        case .blurry: return "Blurry"
        case .oldScreenshots: return "Old screenshots"
        case .documents: return "Receipts & documents"
        case .pocketShots: return "Pocket shots"
        case .hugeVideos: return "Giant videos"
        case .liveBursts: return "Live Photo bursts"
        }
    }

    var subtitle: String {
        switch self {
        case .nearDuplicates: return "Pick the best, drop the rest"
        case .blurry: return "Shaky and out of focus"
        case .oldScreenshots: return "Older than 30 days"
        case .documents: return "Receipts, notes and paperwork"
        case .pocketShots: return "Dark or blank frames"
        case .hugeVideos: return "Over 150 MB each"
        case .liveBursts: return "Bursts and rapid-fire Live Photos"
        }
    }

    var systemImage: String {
        switch self {
        case .nearDuplicates: return SmartStackKind.nearDuplicates.systemImage
        case .blurry: return SmartStackKind.blurry.systemImage
        case .oldScreenshots: return SmartStackKind.oldScreenshots.systemImage
        case .documents: return SmartStackKind.documents.systemImage
        case .pocketShots: return SmartStackKind.pocketShots.systemImage
        case .hugeVideos: return SmartStackKind.largeVideos.systemImage
        case .liveBursts: return "livephoto"
        }
    }

    var tint: Color {
        switch self {
        case .nearDuplicates: return PicnicColor.lavender
        case .blurry: return PicnicColor.orchid
        case .oldScreenshots: return PicnicColor.lime
        case .documents: return PicnicColor.offWhite
        case .pocketShots: return PicnicColor.violet
        case .hugeVideos: return PicnicColor.coral
        case .liveBursts: return PicnicColor.pink
        }
    }

    /// Cards that depend on Vision results (the others come straight from PhotoKit).
    var needsAnalysis: Bool {
        switch self {
        case .nearDuplicates, .blurry, .documents, .pocketShots: return true
        case .oldScreenshots, .hugeVideos, .liveBursts: return false
        }
    }

    /// `DeckSource.ref` for the deck this card opens.
    var deckRef: String { "smart:\(rawValue)" }
}

struct SmartStackSummary: Identifiable {
    let card: SmartStackCard
    /// Deck order. For near-duplicates: every shot except each group's best.
    let assetIDs: [String]
    let bytes: Int64
    /// Near-duplicates only.
    var groupCount: Int = 0
    var id: String { card.rawValue }
    var count: Int { assetIDs.count }
}

struct DuplicateGroupSummary: Identifiable, Hashable {
    let id: UUID
    /// Oldest first.
    let assetIDs: [String]
    let bestID: String?
    /// Size of everything except the best shot.
    let extraBytes: Int64
    let date: Date?

    var extraIDs: [String] { assetIDs.filter { $0 != bestID } }
}

struct SmartStacksSnapshot {
    var summaries: [SmartStackCard: SmartStackSummary] = [:]
    var duplicateGroups: [DuplicateGroupSummary] = []
    var analyzedCount = 0

    func summary(_ card: SmartStackCard) -> SmartStackSummary {
        summaries[card] ?? SmartStackSummary(card: card, assetIDs: [], bytes: 0)
    }
}

/// Builds the hub's counts and decks off the main thread from SwiftData + PhotoKit.
enum SmartStacksLoader {
    static func load(container: ModelContainer) async -> SmartStacksSnapshot {
        await Task.detached(priority: .userInitiated) {
            build(container: container)
        }.value
    }

    static func loadDuplicateGroups(container: ModelContainer) async -> [DuplicateGroupSummary] {
        await Task.detached(priority: .userInitiated) {
            let assets = AnalysisSnapshot.loadSync(container: container)
            var byID: [String: AnalyzedAsset] = [:]
            for asset in assets { byID[asset.id] = asset }
            return duplicateGroups(container: container, byID: byID)
        }.value
    }

    private static func build(container: ModelContainer) -> SmartStacksSnapshot {
        let assets = AnalysisSnapshot.loadSync(container: container)
        var byID: [String: AnalyzedAsset] = [:]
        for asset in assets { byID[asset.id] = asset }

        var snapshot = SmartStacksSnapshot()
        snapshot.analyzedCount = assets.filter { $0.isAnalyzed && $0.isImage }.count

        func summary(_ card: SmartStackCard, _ items: [AnalyzedAsset]) -> SmartStackSummary {
            SmartStackSummary(card: card, assetIDs: items.map(\.id), bytes: items.reduce(Int64(0)) { $0 + $1.byteSize })
        }

        let open = assets.filter { $0.isOpen && $0.isAnalyzed }
        snapshot.summaries[.blurry] = summary(.blurry, open.filter(\.isBlurry).sorted { ($0.blurScore ?? 0) < ($1.blurScore ?? 0) })
        snapshot.summaries[.pocketShots] = summary(.pocketShots, open.filter(\.isDark).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) })
        snapshot.summaries[.documents] = summary(.documents, open.filter { $0.isDocument && !$0.isScreenshot }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) })

        let groups = duplicateGroups(container: container, byID: byID)
        snapshot.duplicateGroups = groups
        let extras = groups.flatMap(\.extraIDs)
        snapshot.summaries[.nearDuplicates] = SmartStackSummary(
            card: .nearDuplicates,
            assetIDs: extras,
            bytes: groups.reduce(Int64(0)) { $0 + $1.extraBytes },
            groupCount: groups.count
        )

        snapshot.summaries[.oldScreenshots] = oldScreenshots(byID: byID)
        snapshot.summaries[.hugeVideos] = hugeVideos(byID: byID)
        snapshot.summaries[.liveBursts] = liveBursts(byID: byID)
        return snapshot
    }

    // MARK: Near-duplicates

    private static func duplicateGroups(container: ModelContainer, byID: [String: AnalyzedAsset]) -> [DuplicateGroupSummary] {
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<SimilarGroup>(predicate: #Predicate<SimilarGroup> { $0.resolved == false })
        let groups = (try? context.fetch(descriptor)) ?? []
        let archived = Decision.archived.rawValue
        var result: [DuplicateGroupSummary] = []
        for group in groups {
            let members = group.members
                .filter { $0.decisionRaw != archived }
                .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            guard members.count >= 2,
                  members.contains(where: { byID[$0.assetID]?.isOpen ?? true }) else { continue }
            let ids = members.map(\.assetID)
            let best = group.bestAssetID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            let extraBytes = members.filter { $0.assetID != best }.reduce(Int64(0)) { $0 + $1.byteSize }
            result.append(DuplicateGroupSummary(id: group.id, assetIDs: ids, bestID: best, extraBytes: extraBytes, date: members.first?.creationDate))
        }
        return result.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    // MARK: PhotoKit-backed stacks

    private static func isOpen(_ id: String, _ byID: [String: AnalyzedAsset]) -> Bool {
        byID[id]?.isOpen ?? true
    }

    /// Sizes from SwiftData when known, otherwise read from PhotoKit (capped; the rest are estimated).
    private static func measureSizes(of assets: [PHAsset], byID: [String: AnalyzedAsset], readLimit: Int) -> (perAsset: [String: Int64], total: Int64) {
        var perAsset: [String: Int64] = [:]
        var reads = 0
        var unknown = 0
        var total: Int64 = 0
        for asset in assets {
            let id = asset.localIdentifier
            if let known = byID[id]?.byteSize, known > 0 {
                perAsset[id] = known
                total += known
            } else if reads < readLimit {
                let size = PhotoLibraryService.byteSize(of: asset)
                reads += 1
                perAsset[id] = size
                total += size
            } else {
                unknown += 1
            }
        }
        let measured = assets.count - unknown
        if unknown > 0, measured > 0 {
            total += total / Int64(measured) * Int64(unknown)
        }
        return (perAsset, total)
    }

    private static func fetchArray(_ result: PHFetchResult<PHAsset>) -> [PHAsset] {
        guard result.count > 0 else { return [] }
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    private static func oldScreenshots(byID: [String: AnalyzedAsset]) -> SmartStackSummary {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()),
              let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil).firstObject
        else { return SmartStackSummary(card: .oldScreenshots, assetIDs: [], bytes: 0) }
        let options = PhotoLibraryService.makeOptions(
            mediaTypes: [.image],
            predicate: NSPredicate(format: "creationDate < %@", cutoff as NSDate),
            ascending: true
        )
        let assets = fetchArray(PHAsset.fetchAssets(in: album, options: options)).filter { isOpen($0.localIdentifier, byID) }
        let sizes = measureSizes(of: assets, byID: byID, readLimit: 600)
        return SmartStackSummary(card: .oldScreenshots, assetIDs: assets.map(\.localIdentifier), bytes: sizes.total)
    }

    private static func hugeVideos(byID: [String: AnalyzedAsset]) -> SmartStackSummary {
        let options = PhotoLibraryService.makeOptions(mediaTypes: [.video], ascending: false)
        let videos = fetchArray(PHAsset.fetchAssets(with: options)).filter { isOpen($0.localIdentifier, byID) }
        let sizes = measureSizes(of: videos, byID: byID, readLimit: 2_000)
        let huge = videos
            .compactMap { asset -> (String, Int64)? in
                guard let size = sizes.perAsset[asset.localIdentifier], size >= AnalysisThresholds.hugeVideoBytes else { return nil }
                return (asset.localIdentifier, size)
            }
            .sorted { $0.1 > $1.1 }
        return SmartStackSummary(card: .hugeVideos, assetIDs: huge.map(\.0), bytes: huge.reduce(Int64(0)) { $0 + $1.1 })
    }

    private static func liveBursts(byID: [String: AnalyzedAsset]) -> SmartStackSummary {
        var ids: [String] = []
        var seen = Set<String>()
        var assets: [PHAsset] = []

        if let bursts = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumBursts, options: nil).firstObject {
            let options = PhotoLibraryService.makeOptions(mediaTypes: [.image], ascending: true)
            options.includeAllBurstAssets = true
            for asset in fetchArray(PHAsset.fetchAssets(in: bursts, options: options)) where seen.insert(asset.localIdentifier).inserted {
                assets.append(asset)
            }
        }

        // Runs of 3+ Live Photos taken within a few seconds of each other.
        let livePredicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", Int(PHAssetMediaSubtype.photoLive.rawValue))
        let live = fetchArray(PHAsset.fetchAssets(with: PhotoLibraryService.makeOptions(mediaTypes: [.image], predicate: livePredicate, ascending: true)))
        var run: [PHAsset] = []
        func flushRun() {
            if run.count >= 3 {
                for asset in run where seen.insert(asset.localIdentifier).inserted {
                    assets.append(asset)
                }
            }
            run.removeAll()
        }
        for asset in live {
            if let last = run.last?.creationDate, let date = asset.creationDate, date.timeIntervalSince(last) <= 4 {
                run.append(asset)
            } else {
                flushRun()
                run = [asset]
            }
        }
        flushRun()

        assets = assets
            .filter { isOpen($0.localIdentifier, byID) }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        ids = assets.map(\.localIdentifier)
        let sizes = measureSizes(of: assets, byID: byID, readLimit: 800)
        return SmartStackSummary(card: .liveBursts, assetIDs: ids, bytes: sizes.total)
    }
}
