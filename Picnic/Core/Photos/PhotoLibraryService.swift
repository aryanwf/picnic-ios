import Foundation
import Observation
import Photos
import PhotosUI
import UIKit

// MARK: - Value types

/// Photo library access, simplified from `PHAuthorizationStatus`.
enum PhotoAuthorization: Equatable {
    case notDetermined, restricted, denied, authorized, limited

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .limited: self = .limited
        @unknown default: self = .denied
        }
    }

    /// True for full or limited access.
    var canRead: Bool { self == .authorized || self == .limited }
}

/// A Photos album (user album or smart album).
struct PhotoAlbum: Identifiable, Hashable {
    /// `PHAssetCollection.localIdentifier`
    let id: String
    let title: String
    let assetCount: Int
    let isSmartAlbum: Bool
}

/// Asset count for one calendar month (Today tab month list).
struct MonthSummary: Identifiable, Hashable {
    let month: YearMonth
    let assetCount: Int
    var id: String { month.key }
}

/// Asset count for one year (onboarding "your life in photos").
struct YearSummary: Identifiable, Hashable {
    let year: Int
    let assetCount: Int
    var id: Int { year }
}

/// The result of a batch delete. `.cancelled` means the user dismissed the system confirmation.
enum DeleteResult: Equatable {
    case deleted(count: Int)
    case cancelled
}

enum PhotoLibraryError: Error {
    case notAuthorized
    case creationFailed
}

// MARK: - Service

/// The single entry point to PhotoKit. Inject it with `.environment(photoLibrary)` and read it with
/// `@Environment(PhotoLibraryService.self) private var photos`.
///
/// - Fetch methods are synchronous and thread-safe. For big libraries, call them off the main thread
///   or use the `load…` async wrappers.
/// - Mutations (`deleteAssets`, `setFavorite`, `addAssets`, `createAlbum`) are async and go through
///   `PHPhotoLibrary.performChanges`. Deletion shows the system confirmation and moves items to Recently Deleted.
/// - `changeToken` increases on every library change. Observe it with `.onChange(of: photos.changeToken)` to refetch.
@Observable
final class PhotoLibraryService: NSObject, PHPhotoLibraryChangeObserver {
    private(set) var authorization: PhotoAuthorization
    /// Incremented (on the main thread) whenever the photo library changes.
    private(set) var changeToken: Int = 0
    /// The most recent change, for fine-grained diffing (`change.changeDetails(for:)`).
    @ObservationIgnored private(set) var lastChange: PHChange?

    /// Shared caching image manager. Use `startCaching` / `stopCaching` for upcoming cards.
    let imageManager = PHCachingImageManager()

    private let library: PHPhotoLibrary
    @ObservationIgnored private var isObserving = false

    init(library: PHPhotoLibrary = PHPhotoLibrary.shared()) {
        self.library = library
        self.authorization = PhotoAuthorization(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        super.init()
        imageManager.allowsCachingHighQualityImages = false
        startObservingIfAuthorized()
    }

    deinit {
        if isObserving {
            library.unregisterChangeObserver(self)
        }
    }

    // MARK: Authorization

    /// Re-reads the current status (call it when the app becomes active).
    @MainActor
    func refreshAuthorization() {
        authorization = PhotoAuthorization(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        startObservingIfAuthorized()
    }

    /// Shows the system prompt if needed and returns the resulting access level.
    @MainActor
    @discardableResult
    func requestAuthorization() async -> PhotoAuthorization {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorization = PhotoAuthorization(status)
        startObservingIfAuthorized()
        return authorization
    }

    /// With limited access, lets the user pick more photos.
    @MainActor
    func presentLimitedLibraryPicker() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.keyWindow?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController {
            top = presented
        }
        library.presentLimitedLibraryPicker(from: top)
    }

    private func startObservingIfAuthorized() {
        guard !isObserving, authorization.canRead else { return }
        library.register(self)
        isObserving = true
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastChange = changeInstance
            self.changeToken &+= 1
        }
    }

    // MARK: Fetch options

    /// Fetch options limited to `mediaTypes`, sorted by creation date.
    static func makeOptions(
        mediaTypes: [PHAssetMediaType] = [.image, .video],
        predicate: NSPredicate? = nil,
        ascending: Bool = true,
        limit: Int = 0
    ) -> PHFetchOptions {
        let options = PHFetchOptions()
        var predicates: [NSPredicate] = [
            NSPredicate(format: "mediaType IN %@", mediaTypes.map { NSNumber(value: $0.rawValue) })
        ]
        if let predicate {
            predicates.append(predicate)
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: ascending)]
        options.fetchLimit = limit
        options.includeHiddenAssets = false
        return options
    }

    private static func dateRangePredicate(_ interval: DateInterval) -> NSPredicate {
        NSPredicate(format: "creationDate >= %@ AND creationDate < %@", interval.start as NSDate, interval.end as NSDate)
    }

    private static func array(_ result: PHFetchResult<PHAsset>) -> [PHAsset] {
        guard result.count > 0 else { return [] }
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    // MARK: Fetching

    /// Lazy fetch result of the whole library (cheap, even for 50k+ items).
    func fetchAllAssets(mediaTypes: [PHAssetMediaType] = [.image, .video], ascending: Bool = false) -> PHFetchResult<PHAsset> {
        PHAsset.fetchAssets(with: Self.makeOptions(mediaTypes: mediaTypes, ascending: ascending))
    }

    func totalAssetCount(mediaTypes: [PHAssetMediaType] = [.image, .video]) -> Int {
        fetchAllAssets(mediaTypes: mediaTypes).count
    }

    /// Ordered assets for any deck source.
    func fetchAssets(for source: DeckSource) -> [PHAsset] {
        switch source {
        case .month(let month):
            return fetchAssets(in: month)
        case .onThisDay(let date):
            return fetchOnThisDay(date)
        case .shuffle(let seed):
            return fetchShuffle(seed: seed)
        case .screenshots:
            return fetchScreenshots()
        case .album(let id, _):
            return fetchAssets(inAlbum: id)
        case .assets(_, _, _, let ids):
            return fetchAssets(withIDs: ids)
        }
    }

    /// All photos and videos created in `month`, oldest first.
    func fetchAssets(in month: YearMonth, mediaTypes: [PHAssetMediaType] = [.image, .video]) -> [PHAsset] {
        let options = Self.makeOptions(mediaTypes: mediaTypes, predicate: Self.dateRangePredicate(month.dateInterval()))
        return Self.array(PHAsset.fetchAssets(with: options))
    }

    /// Photos and videos taken on this calendar day in earlier years, newest year first.
    func fetchOnThisDay(_ date: Date = Date(), yearsBack: Int = 30, calendar: Calendar = .current) -> [PHAsset] {
        let startOfDay = calendar.startOfDay(for: date)
        var ranges: [NSPredicate] = []
        for offset in 1...max(1, yearsBack) {
            guard let start = calendar.date(byAdding: .year, value: -offset, to: startOfDay),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            ranges.append(Self.dateRangePredicate(DateInterval(start: start, end: end)))
        }
        let options = Self.makeOptions(predicate: NSCompoundPredicate(orPredicateWithSubpredicates: ranges), ascending: false)
        return Self.array(PHAsset.fetchAssets(with: options))
    }

    /// `limit` random photos/videos from the whole library. The same seed gives the same deck.
    func fetchShuffle(seed: Int, limit: Int = 100) -> [PHAsset] {
        let all = fetchAllAssets()
        guard all.count > 0 else { return [] }
        var rng = SeededGenerator(seed: UInt64(truncatingIfNeeded: seed))
        var indices = IndexSet()
        let target = min(limit, all.count)
        if target * 2 >= all.count {
            indices = IndexSet(Array(0..<all.count).shuffled(using: &rng).prefix(target))
        } else {
            while indices.count < target {
                indices.insert(Int.random(in: 0..<all.count, using: &rng))
            }
        }
        return all.objects(at: indices).shuffled(using: &rng)
    }

    /// Screenshots (from the Screenshots smart album), newest first. Optionally only those older than `olderThan`.
    func fetchScreenshots(olderThan: Date? = nil) -> [PHAsset] {
        guard let album = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil
        ).firstObject else { return [] }
        let predicate = olderThan.map { NSPredicate(format: "creationDate < %@", $0 as NSDate) }
        let options = Self.makeOptions(mediaTypes: [.image], predicate: predicate, ascending: false)
        return Self.array(PHAsset.fetchAssets(in: album, options: options))
    }

    /// Assets of a smart album subtype (videos, Live Photos, bursts, screen recordings…), newest first.
    func fetchSmartAlbum(_ subtype: PHAssetCollectionSubtype, mediaTypes: [PHAssetMediaType] = [.image, .video]) -> [PHAsset] {
        guard let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil).firstObject else {
            return []
        }
        return Self.array(PHAsset.fetchAssets(in: album, options: Self.makeOptions(mediaTypes: mediaTypes, ascending: false)))
    }

    /// User albums (plus smart albums if requested), with photo/video counts. Empty albums are skipped.
    func fetchAlbums(includeSmartAlbums: Bool = false) -> [PhotoAlbum] {
        var albums: [PhotoAlbum] = []
        let countOptions = Self.makeOptions()

        func collect(_ collections: PHFetchResult<PHAssetCollection>, smart: Bool) {
            collections.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: countOptions).count
                guard count > 0 else { return }
                albums.append(PhotoAlbum(
                    id: collection.localIdentifier,
                    title: collection.localizedTitle ?? "Untitled",
                    assetCount: count,
                    isSmartAlbum: smart
                ))
            }
        }

        collect(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil), smart: false)
        if includeSmartAlbums {
            collect(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil), smart: true)
        }
        return albums
    }

    /// Assets in an album, oldest first.
    func fetchAssets(inAlbum albumID: String) -> [PHAsset] {
        guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return []
        }
        return Self.array(PHAsset.fetchAssets(in: collection, options: Self.makeOptions()))
    }

    /// Assets for the given IDs, in the same order. IDs that no longer exist are dropped.
    func fetchAssets(withIDs ids: [String]) -> [PHAsset] {
        guard !ids.isEmpty else { return [] }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        result.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        return ids.compactMap { byID[$0] }
    }

    func asset(withID id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Months that contain photos/videos, newest first. Walks the whole library, so call it off the main thread.
    func monthSummaries(mediaTypes: [PHAssetMediaType] = [.image, .video]) -> [MonthSummary] {
        var counts: [YearMonth: Int] = [:]
        let calendar = Calendar.current
        fetchAllAssets(mediaTypes: mediaTypes).enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            counts[YearMonth(date: date, calendar: calendar), default: 0] += 1
        }
        return counts.map { MonthSummary(month: $0.key, assetCount: $0.value) }.sorted { $0.month > $1.month }
    }

    /// Photo/video counts per year, oldest first. Walks the whole library, so call it off the main thread.
    func yearSummaries(mediaTypes: [PHAssetMediaType] = [.image, .video]) -> [YearSummary] {
        var counts: [Int: Int] = [:]
        let calendar = Calendar.current
        fetchAllAssets(mediaTypes: mediaTypes).enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            counts[calendar.component(.year, from: date), default: 0] += 1
        }
        return counts.map { YearSummary(year: $0.key, assetCount: $0.value) }.sorted { $0.year < $1.year }
    }

    // MARK: Async wrappers (run off the main thread)

    func loadAssets(for source: DeckSource) async -> [PHAsset] {
        await Task.detached(priority: .userInitiated) { self.fetchAssets(for: source) }.value
    }

    func loadMonthSummaries() async -> [MonthSummary] {
        await Task.detached(priority: .userInitiated) { self.monthSummaries() }.value
    }

    func loadYearSummaries() async -> [YearSummary] {
        await Task.detached(priority: .userInitiated) { self.yearSummaries() }.value
    }

    func loadAlbums(includeSmartAlbums: Bool = false) async -> [PhotoAlbum] {
        await Task.detached(priority: .userInitiated) { self.fetchAlbums(includeSmartAlbums: includeSmartAlbums) }.value
    }

    // MARK: Mutations

    /// Deletes the assets in one batch. iOS shows its confirmation dialog, and the items go to Recently Deleted.
    /// Returns `.cancelled` if the user declines. Other errors are thrown.
    func deleteAssets(withIDs ids: [String]) async throws -> DeleteResult {
        guard !ids.isEmpty else { return .deleted(count: 0) }
        let count = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).count
        guard count > 0 else { return .deleted(count: 0) }
        do {
            try await library.performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
            return .deleted(count: count)
        } catch {
            if Self.isUserCancellation(error) { return .cancelled }
            throw error
        }
    }

    /// Sets the Favorite flag in Apple Photos.
    func setFavorite(_ isFavorite: Bool, assetID: String) async throws {
        try await library.performChanges {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
            PHAssetChangeRequest(for: asset).isFavorite = isFavorite
        }
    }

    /// Adds assets to an existing album.
    func addAssets(withIDs ids: [String], toAlbumID albumID: String) async throws {
        try await library.performChanges {
            guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject,
                  let request = PHAssetCollectionChangeRequest(for: collection) else { return }
            request.addAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
        }
    }

    /// Creates a user album and returns its local identifier.
    func createAlbum(named title: String) async throws -> String {
        let box = IdentifierBox()
        try await library.performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            box.value = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.value else { throw PhotoLibraryError.creationFailed }
        return id
    }

    static func isUserCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == "PHPhotosErrorDomain" && nsError.code == 3072
    }

    // MARK: Sizes

    /// On-disk size of an asset: the sum of all its resources. Reads resource metadata, so it may be slow in bulk.
    static func byteSize(of asset: PHAsset) -> Int64 {
        sizeInfo(of: asset).bytes
    }

    /// Size and composition of an asset, i.e. what deleting it frees. Every resource counts: a Live Photo's
    /// still and paired video, and for edited assets both the original and the rendered full-size copies
    /// (plus the small adjustment data). Call it off the main thread; `AssetSizeProvider` caches it.
    static func sizeInfo(of asset: PHAsset) -> AssetSize {
        let resources = PHAssetResource.assetResources(for: asset)
        var bytes: Int64 = 0
        var hasPairedVideo = false
        var isEdited = false
        for resource in resources {
            bytes += (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
            switch resource.type {
            case .pairedVideo, .fullSizePairedVideo, .adjustmentBasePairedVideo:
                hasPairedVideo = true
            default:
                break
            }
            switch resource.type {
            case .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo, .adjustmentData:
                isEdited = true
            default:
                break
            }
        }
        return AssetSize(
            bytes: bytes,
            isLivePhoto: hasPairedVideo || asset.mediaSubtypes.contains(.photoLive),
            isEdited: isEdited
        )
    }

    static func byteSize(of assets: [PHAsset]) -> Int64 {
        assets.reduce(Int64(0)) { $0 + byteSize(of: $1) }
    }

    // MARK: Images

    /// Loads an image once. Set `fast` for a quick low-quality thumbnail, or leave it off for the best quality at `targetSize`.
    /// `targetSize` is in pixels (multiply points by the display scale).
    func image(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill,
        fast: Bool = false
    ) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .fastFormat : .highQualityFormat
        options.resizeMode = fast ? .fast : .exact
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        let manager = imageManager
        return await withCheckedContinuation { continuation in
            manager.requestImage(for: asset, targetSize: targetSize, contentMode: contentMode, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    func image(forAssetID id: String, targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) async -> UIImage? {
        guard let asset = asset(withID: id) else { return nil }
        return await image(for: asset, targetSize: targetSize, contentMode: contentMode)
    }

    func startCaching(_ assets: [PHAsset], targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) {
        imageManager.startCachingImages(for: assets, targetSize: targetSize, contentMode: contentMode, options: nil)
    }

    func stopCaching(_ assets: [PHAsset], targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) {
        imageManager.stopCachingImages(for: assets, targetSize: targetSize, contentMode: contentMode, options: nil)
    }

    func stopCachingAll() {
        imageManager.stopCachingImagesForAllAssets()
    }
}

extension PhotoLibraryService: @unchecked Sendable {}

private final class IdentifierBox: @unchecked Sendable {
    var value: String?
}

// MARK: - Helpers

/// Deterministic RNG (SplitMix64) so a shuffle seed gives the same deck again.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension PHAsset {
    var isScreenshot: Bool { mediaSubtypes.contains(.photoScreenshot) }
    var isLivePhoto: Bool { mediaSubtypes.contains(.photoLive) }
    var isVideo: Bool { mediaType == .video }
    var isBurst: Bool { representsBurst || burstIdentifier != nil }
}
