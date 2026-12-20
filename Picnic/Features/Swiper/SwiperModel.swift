import Observation
import Photos
import SwiftData
import SwiftUI
import UIKit

/// A swipe result.
enum SwipeAction: String, CaseIterable {
    case keep, archive, later

    var decision: Decision {
        switch self {
        case .keep: return .kept
        case .archive: return .archived
        case .later: return .later
        }
    }

    var stampText: String {
        switch self {
        case .keep: return "KEEP"
        case .archive: return "ARCHIVE"
        case .later: return "LATER"
        }
    }

    var color: Color {
        switch self {
        case .keep: return PicnicColor.keep
        case .archive: return PicnicColor.archive
        case .later: return PicnicColor.album
        }
    }

    var accessibilityName: String {
        switch self {
        case .keep: return "Keep"
        case .archive: return "Archive"
        case .later: return "Maybe later"
        }
    }
}

/// One undoable step.
struct SwipeStep {
    enum Kind {
        case decision(SwipeAction)
        /// The new favorite value.
        case favorite(Bool)
    }

    let kind: Kind
    let assetID: String
    /// Deck index of the asset when the step happened.
    let index: Int
    let previousDecision: Decision
    let previousDecidedAt: Date?
    let bytes: Int64
}

/// Deck state for the swiper: the assets, the current position, undo history, session counters,
/// image prefetching and the background tint.
@MainActor
@Observable
final class SwiperModel {
    let deck: DeckSource

    private(set) var assets: [PHAsset] = []
    private(set) var index: Int = 0
    private(set) var isLoading: Bool = true
    private(set) var history: [SwipeStep] = []
    /// Loaded card images by asset ID (current card and the next few).
    private(set) var images: [String: UIImage] = [:]
    private(set) var tint: Color?
    private(set) var favoriteIDs: Set<String> = []

    private(set) var keptCount: Int = 0
    private(set) var archivedCount: Int = 0
    private(set) var laterCount: Int = 0
    private(set) var bytesMarked: Int64 = 0
    private(set) var sessionFavorites: Set<String> = []

    /// Card image size in pixels. Set it from the card's layout size.
    @ObservationIgnored var imagePixelSize: CGSize = CGSize(width: 1170, height: 1700)
    @ObservationIgnored var mutedTint: Bool = false

    @ObservationIgnored private var photos: PhotoLibraryService?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var session: SortSession?
    @ObservationIgnored private var cachedIDs: [String: PHAsset] = [:]
    @ObservationIgnored private var loadingIDs: Set<String> = []
    @ObservationIgnored private var tints: [String: Color] = [:]
    @ObservationIgnored private var finishedStats: SessionSummaryStats?
    @ObservationIgnored private var hasLoaded = false
    /// Assets whose cached size was already copied into their AssetRecord (or found there).
    @ObservationIgnored private var persistedSizeIDs: Set<String> = []

    /// How many cards are rendered in the stack.
    static let visibleCount = 3
    /// How far ahead images are cached.
    static let prefetchCount = 6

    init(deck: DeckSource) {
        self.deck = deck
    }

    // MARK: Derived

    var current: PHAsset? { index < assets.count ? assets[index] : nil }

    var visibleAssets: [PHAsset] {
        guard index < assets.count else { return [] }
        return Array(assets[index..<min(index + Self.visibleCount, assets.count)])
    }

    /// The cards after the current one, up to `prefetchCount` (for video prefetching).
    var upcomingAssets: [PHAsset] {
        let lower = index + 1
        let upper = min(index + Self.prefetchCount, assets.count)
        guard lower < upper else { return [] }
        return Array(assets[lower..<upper])
    }

    var total: Int { assets.count }
    var sortedCount: Int { keptCount + archivedCount + laterCount }
    var favoritedCount: Int { sessionFavorites.count }
    var progress: Double { total == 0 ? 0 : Double(index) / Double(total) }
    var isFinished: Bool { !isLoading && !assets.isEmpty && index >= assets.count }
    var canUndo: Bool { !history.isEmpty }

    func isFavorite(_ asset: PHAsset) -> Bool { favoriteIDs.contains(asset.localIdentifier) }

    // MARK: Loading

    func load(photos: PhotoLibraryService, context: ModelContext) async {
        guard !hasLoaded else { return }
        hasLoaded = true
        self.photos = photos
        self.context = context
        isLoading = true

        let fetched = await photos.loadAssets(for: deck)
        let skip = Self.skippedIDs(in: context)
        assets = fetched.filter { !skip.contains($0.localIdentifier) }
        favoriteIDs = Set(assets.filter { $0.isFavorite }.map { $0.localIdentifier })
        index = 0
        isLoading = false
        prefetch()
    }

    /// Kept and archived assets are skipped. "Later" assets come back on another day.
    private static func skippedIDs(in context: ModelContext) -> Set<String> {
        let undecided = Decision.undecided.rawValue
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.decisionRaw != undecided })
        let records = (try? context.fetch(descriptor)) ?? []
        let calendar = Calendar.current
        var ids = Set<String>()
        for record in records {
            switch record.decision {
            case .kept, .archived:
                ids.insert(record.assetID)
            case .later:
                if let decidedAt = record.decidedAt, calendar.isDateInToday(decidedAt) {
                    ids.insert(record.assetID)
                }
            case .undecided:
                break
            }
        }
        return ids
    }

    // MARK: Actions

    /// Records `action` for the current card and advances.
    func commit(_ action: SwipeAction) {
        guard let asset = current, let context else { return }
        let id = asset.localIdentifier
        let existing = context.assetRecord(id: id)
        let previousDecision = existing?.decision ?? .undecided
        let previousDecidedAt = existing?.decidedAt

        let record = context.setDecision(
            action.decision,
            for: asset,
            knownByteSize: AssetSizeProvider.shared.size(for: id)?.bytes
        )
        let bytes: Int64 = action == .archive ? record.byteSize : 0

        history.append(SwipeStep(
            kind: .decision(action),
            assetID: id,
            index: index,
            previousDecision: previousDecision,
            previousDecidedAt: previousDecidedAt,
            bytes: bytes
        ))

        switch action {
        case .keep: keptCount += 1
        case .archive: archivedCount += 1
        case .later: laterCount += 1
        }
        bytesMarked += bytes
        index += 1

        syncSession()
        save()
        prefetch()
    }

    /// Toggles the favorite flag of the current card (synced to Apple Photos). Returns the new value.
    @discardableResult
    func toggleFavorite() -> Bool {
        guard let asset = current, let context else { return false }
        let id = asset.localIdentifier
        let newValue = !favoriteIDs.contains(id)
        let record = context.upsertAssetRecord(for: asset)

        history.append(SwipeStep(
            kind: .favorite(newValue),
            assetID: id,
            index: index,
            previousDecision: record.decision,
            previousDecidedAt: record.decidedAt,
            bytes: 0
        ))

        applyFavorite(newValue, assetID: id, record: record)
        syncSession()
        save()
        return newValue
    }

    /// Reverts the last step. Returns the undone swipe action (nil for favorite toggles or an empty history).
    @discardableResult
    func undo() -> SwipeAction? {
        guard let step = history.popLast(), let context else { return nil }
        var undoneAction: SwipeAction?

        switch step.kind {
        case .decision(let action):
            if let record = context.assetRecord(id: step.assetID) {
                record.decisionRaw = step.previousDecision.rawValue
                record.decidedAt = step.previousDecidedAt
            }
            switch action {
            case .keep: keptCount = max(0, keptCount - 1)
            case .archive: archivedCount = max(0, archivedCount - 1)
            case .later: laterCount = max(0, laterCount - 1)
            }
            bytesMarked = max(0, bytesMarked - step.bytes)
            index = min(step.index, assets.count)
            undoneAction = action
        case .favorite(let newValue):
            index = min(step.index, assets.count)
            applyFavorite(!newValue, assetID: step.assetID, record: context.assetRecord(id: step.assetID))
        }

        finishedStats = nil
        syncSession()
        save()
        prefetch()
        return undoneAction
    }

    private func applyFavorite(_ value: Bool, assetID: String, record: AssetRecord?) {
        if value {
            favoriteIDs.insert(assetID)
            sessionFavorites.insert(assetID)
        } else {
            favoriteIDs.remove(assetID)
            sessionFavorites.remove(assetID)
        }
        record?.isFavorite = value
        if let photos {
            Task {
                try? await photos.setFavorite(value, assetID: assetID)
            }
        }
    }

    // MARK: Session

    private func syncSession() {
        guard let context else { return }
        if session == nil {
            guard sortedCount > 0 || favoritedCount > 0 else { return }
            let newSession = SortSession(source: deck)
            context.insert(newSession)
            session = newSession
        }
        guard let session else { return }
        session.keptCount = keptCount
        session.archivedCount = archivedCount
        session.laterCount = laterCount
        session.favoritedCount = favoritedCount
        session.bytesMarked = bytesMarked
    }

    /// Ends the session (once), bumps the streak if anything was sorted, and returns the summary.
    func finishSession(deckFinished: Bool) -> SessionSummaryStats {
        if let finishedStats { return finishedStats }
        var streak = 0
        var bumped = false
        if let context {
            syncSession()
            session?.endedAt = Date()
            // The streak is derived from saved decisions and sessions, so persist them first.
            save()
            if sortedCount > 0 {
                let result = SessionStreak.bump(in: context)
                streak = result.count
                bumped = result.bumped
            } else {
                streak = SessionStreak.current(in: context)
            }
            save()
        }
        let stats = SessionSummaryStats(
            deckTitle: deck.title,
            kept: keptCount,
            archived: archivedCount,
            later: laterCount,
            favorited: favoritedCount,
            bytesMarked: bytesMarked,
            streak: streak,
            streakBumped: bumped,
            deckFinished: deckFinished
        )
        finishedStats = stats
        return stats
    }

    private func save() {
        do {
            try context?.save()
        } catch {
            print("SwiperModel: save failed: \(error)")
        }
    }

    // MARK: Images & prefetching

    /// Caches upcoming cards in `PHCachingImageManager`, loads images for the visible stack, and updates the tint.
    func prefetch() {
        guard let photos else { return }
        let upper = min(index + Self.prefetchCount, assets.count)
        let window: [PHAsset] = index < upper ? Array(assets[index..<upper]) : []
        let windowIDs = Set(window.map { $0.localIdentifier })

        let stale = cachedIDs.filter { !windowIDs.contains($0.key) }.map { $0.value }
        if !stale.isEmpty {
            photos.stopCaching(stale, targetSize: imagePixelSize)
            for asset in stale { cachedIDs[asset.localIdentifier] = nil }
        }
        let fresh = window.filter { cachedIDs[$0.localIdentifier] == nil }
        if !fresh.isEmpty {
            photos.startCaching(fresh, targetSize: imagePixelSize)
            for asset in fresh { cachedIDs[asset.localIdentifier] = asset }
        }

        // Keep images for the previous card (fast undo) and the visible stack.
        let keepLower = max(0, index - 1)
        let keepUpper = min(index + Self.visibleCount + 1, assets.count)
        let keepIDs: Set<String> = keepLower < keepUpper
            ? Set(assets[keepLower..<keepUpper].map { $0.localIdentifier })
            : []
        for key in images.keys where !keepIDs.contains(key) {
            images[key] = nil
        }

        for asset in visibleAssets {
            loadImage(for: asset)
        }
        updateTint()
        loadSizes(for: window)
    }

    /// Computes sizes for the current card and the next few in the background (the pills read them from
    /// AssetSizeProvider), and stores them in existing records that have no size yet.
    private func loadSizes(for window: [PHAsset]) {
        let provider = AssetSizeProvider.shared
        provider.prefetch(window)
        let pending = window.filter { !persistedSizeIDs.contains($0.localIdentifier) }
        guard !pending.isEmpty else { return }
        persistedSizeIDs.formUnion(pending.map { $0.localIdentifier })
        Task { [weak self] in
            for asset in pending {
                let size = await provider.size(of: asset)
                guard let self, let context = self.context else { return }
                if size.bytes > 0, let record = context.assetRecord(id: asset.localIdentifier), record.byteSize == 0 {
                    record.byteSize = size.bytes
                }
            }
        }
    }

    func stopCaching() {
        guard let photos else { return }
        photos.stopCaching(Array(cachedIDs.values), targetSize: imagePixelSize)
        cachedIDs.removeAll()
    }

    private func loadImage(for asset: PHAsset) {
        let id = asset.localIdentifier
        guard images[id] == nil, !loadingIDs.contains(id), let photos else { return }
        loadingIDs.insert(id)
        let size = imagePixelSize
        Task { [weak self] in
            // A quick low-res frame first (also used for the tint), then the sharp one.
            let quick = await photos.image(for: asset, targetSize: CGSize(width: 240, height: 240), fast: true)
            if let quick, let self, self.images[id] == nil {
                self.images[id] = quick
                self.computeTint(for: id, from: quick)
            }
            let sharp = await photos.image(for: asset, targetSize: size)
            guard let self else { return }
            if let sharp {
                self.images[id] = sharp
                if self.tints[id] == nil {
                    self.computeTint(for: id, from: sharp)
                }
            }
            self.loadingIDs.remove(id)
        }
    }

    private func computeTint(for id: String, from image: UIImage) {
        guard tints[id] == nil else { return }
        let muted = mutedTint
        Task { [weak self] in
            let color: Color? = await Task.detached(priority: .utility) { () -> Color? in
                guard let average = PhotoTint.averageColor(of: image) else { return nil }
                return PhotoTint.glowColor(from: average, muted: muted)
            }.value
            guard let self, let color else { return }
            self.tints[id] = color
            self.updateTint()
        }
    }

    private func updateTint() {
        guard let id = current?.localIdentifier, let color = tints[id] else { return }
        withAnimation(.easeInOut(duration: 0.6)) {
            tint = color
        }
    }

    // MARK: Accessibility

    func accessibilityLabel(for asset: PHAsset) -> String {
        var parts: [String] = []
        if asset.isVideo {
            parts.append("Video")
        } else if asset.isLivePhoto {
            parts.append("Live Photo")
        } else if asset.isScreenshot {
            parts.append("Screenshot")
        } else {
            parts.append("Photo")
        }
        if let date = asset.creationDate {
            parts.append(date.formatted(date: .long, time: .omitted))
        }
        if let size = AssetSizeProvider.shared.size(for: asset.localIdentifier) {
            parts.append(size.spokenText)
        }
        if isFavorite(asset) {
            parts.append("Favorite")
        }
        return parts.joined(separator: ", ")
    }
}
