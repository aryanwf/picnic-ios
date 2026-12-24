import Observation
import Photos
import SwiftData
import SwiftUI

/// Every Live Photo that could still be shrunk, measured off the main thread from resource sizes and cached by
/// asset until it changes. Picnic's own copies and originals that already have one are left out.
@MainActor
@Observable
final class LivePhotoLibraryModel {
    static let shared = LivePhotoLibraryModel()

    /// Unshrunk Live Photos, biggest Still-only saving first.
    private(set) var items: [LivePhotoItem] = []
    private(set) var measured = 0
    private(set) var total = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    /// Live Photos that already have a smaller copy, and the copies themselves.
    private(set) var doneCount = 0

    @ObservationIgnored private var cache: [String: LivePhotoItem] = [:]
    @ObservationIgnored private var loadedToken: Int?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var sortedMemo: (key: String, list: [LivePhotoItem])?
    @ObservationIgnored private var itemsVersion = 0

    /// Live Photos saving less than this with Still only aren't listed.
    static let minimumSaving: Int64 = 500_000
    /// How many the Shrink tab shows before "See all".
    static let previewLimit = 4

    private init() {}

    static func fetchOptions() -> PHFetchOptions {
        PhotoLibraryService.makeOptions(
            mediaTypes: [.image],
            predicate: NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue),
            ascending: false
        )
    }

    func refresh(photos: PhotoLibraryService, context: ModelContext, force: Bool = false) async {
        guard photos.authorization.canRead else {
            reset()
            return
        }
        let token = photos.changeToken
        if !force, hasLoaded, loadedToken == token, !isLoading { return }

        generation &+= 1
        let current = generation
        isLoading = true
        defer {
            if generation == current {
                isLoading = false
            }
        }

        let copyIDs = context.shrunkCopyIDs()
        let shrunkOriginals = context.shrunkOriginalIDs()
        let fetch = PHAsset.fetchAssets(with: Self.fetchOptions())
        let count = fetch.count
        let previous = cache
        let firstLoad = !hasLoaded
        if firstLoad {
            total = count
            measured = 0
        }

        var nextCache: [String: LivePhotoItem] = [:]
        nextCache.reserveCapacity(count)
        var collected: [LivePhotoItem] = []
        var done = 0
        var index = 0
        while index < count {
            if Task.isCancelled || generation != current { return }
            let end = min(index + 80, count)
            let range = index..<end
            let batch: [LivePhotoItem] = await Task.detached(priority: .utility) {
                fetch.objects(at: IndexSet(integersIn: range)).compactMap { asset in
                    if let cached = previous[asset.localIdentifier], cached.modificationDate == asset.modificationDate {
                        return cached
                    }
                    return LivePhotoItem(asset: asset)
                }
            }.value
            if Task.isCancelled || generation != current { return }
            for item in batch {
                nextCache[item.id] = item
                if item.isPicnicCopy || copyIDs.contains(item.id) || shrunkOriginals.contains(item.id) {
                    done += 1
                } else if item.stillOnlySaving >= Self.minimumSaving {
                    collected.append(item)
                }
            }
            index = end
            if firstLoad {
                measured = end
                doneCount = done
                publish(collected)
            }
        }

        cache = nextCache
        loadedToken = token
        total = count
        measured = count
        doneCount = done
        publish(collected)
        hasLoaded = true
    }

    /// Takes a Live Photo out of the list right after it was shrunk (the next refresh agrees through the store).
    func markShrunk(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        doneCount += 1
        publish(items.filter { $0.id != id })
    }

    func item(withID id: String) -> LivePhotoItem? {
        items.first { $0.id == id }
    }

    /// `items` by the saving of `mode`, biggest first, memoized until the items change.
    func sorted(by mode: LivePhotoShrinkMode) -> [LivePhotoItem] {
        let current = items
        let key = "\(mode.rawValue)|\(itemsVersion)"
        if let memo = sortedMemo, memo.key == key { return memo.list }
        let list = current.sorted { $0.saving(mode) > $1.saving(mode) }
        sortedMemo = (key, list)
        return list
    }

    func totalSaving(_ mode: LivePhotoShrinkMode) -> Int64 {
        items.reduce(Int64(0)) { $0 + $1.saving(mode) }
    }

    private func publish(_ list: [LivePhotoItem]) {
        items = list
        itemsVersion &+= 1
    }

    private func reset() {
        generation &+= 1
        isLoading = false
        items = []
        itemsVersion &+= 1
        cache = [:]
        loadedToken = nil
        total = 0
        measured = 0
        doneCount = 0
        hasLoaded = false
    }
}
