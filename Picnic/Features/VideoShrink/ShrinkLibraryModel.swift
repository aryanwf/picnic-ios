import Observation
import Photos
import SwiftData
import SwiftUI

/// Every video in the library that could still be shrunk, measured off the main thread and cached by asset.
/// Shared by the Shrink tab, its badge, the Today teaser and the batch queue. `MainTabView` keeps it fresh.
///
/// Estimates come from `PHAssetResource` file sizes, duration and pixel size (`ShrinkPreset.estimatedBytes`),
/// never from loading the videos themselves.
@MainActor
@Observable
final class ShrinkLibraryModel {
    static let shared = ShrinkLibraryModel()

    /// Unshrunk originals, largest first. Shrink copies and originals that already have one are left out.
    private(set) var items: [ShrinkVideoItem] = []
    private(set) var measured = 0
    private(set) var total = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    /// Copies made by Video Shrink.
    private(set) var hiddenCopyCount = 0
    /// Originals that already have a shrunk copy.
    private(set) var shrunkOriginalCount = 0
    /// Size of every video in the library, copies included.
    private(set) var libraryVideoBytes: Int64 = 0

    // Summaries, recomputed whenever `items` changes.
    private(set) var potentialSavings: Int64 = 0
    /// Videos with any estimated saving.
    private(set) var savingCount = 0
    /// Videos saving at least `ShrinkVideoItem.bigWinBytes`.
    private(set) var bigWinCount = 0
    /// The top videos by estimated saving (at least `minimumCardSaving` each).
    private(set) var biggestWins: [ShrinkVideoItem] = []
    /// Videos from the last 30 days worth shrinking, newest first.
    private(set) var recent: [ShrinkVideoItem] = []

    /// Frame rate, HDR and iCloud state by asset ID, read in the background for the largest videos.
    private(set) var traits: [String: ShrinkTraits] = [:]
    private(set) var isProbing = false

    /// Videos saving less than this aren't worth a big card.
    static let minimumCardSaving: Int64 = 10_000_000
    static let biggestWinsLimit = 8
    /// How many of the largest videos get their track read for 60 fps / HDR / iCloud.
    static let probeLimit = 300

    @ObservationIgnored private var cache: [String: ShrinkVideoItem] = [:]
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var itemsVersion = 0
    @ObservationIgnored private var listMemo: (key: String, list: [ShrinkVideoItem])?
    @ObservationIgnored private var loadedToken: Int?
    @ObservationIgnored private var generation = 0

    private init() {}

    /// Re-measures the library when it changed since the last load (or always with `force`). Unchanged videos
    /// come from the cache, so a refresh after a library change is cheap. A newer call supersedes a running one.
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
        let fetch = photos.fetchAllAssets(mediaTypes: [.video], ascending: false)
        let count = fetch.count
        let previous = cache
        let firstLoad = !hasLoaded
        if firstLoad {
            total = count
            measured = 0
        }

        var nextCache: [String: ShrinkVideoItem] = [:]
        nextCache.reserveCapacity(count)
        var collected: [ShrinkVideoItem] = []
        collected.reserveCapacity(count)
        var copies = 0
        var originalsDone = 0
        var allBytes: Int64 = 0
        var index = 0
        while index < count {
            if Task.isCancelled || generation != current { return }
            let end = min(index + 60, count)
            let range = index..<end
            let batch: [ShrinkVideoItem] = await Task.detached(priority: .utility) {
                fetch.objects(at: IndexSet(integersIn: range)).map { asset in
                    if let cached = previous[asset.localIdentifier], cached.modificationDate == asset.modificationDate {
                        return cached
                    }
                    return ShrinkVideoItem(asset: asset)
                }
            }.value
            if Task.isCancelled || generation != current { return }
            for item in batch {
                nextCache[item.id] = item
                allBytes += item.bytes
                if item.hasShrinkFilename || copyIDs.contains(item.id) {
                    copies += 1
                } else if shrunkOriginals.contains(item.id) {
                    originalsDone += 1
                } else {
                    collected.append(item)
                }
            }
            index = end
            if firstLoad {
                // The first load fills in as it goes; later refreshes swap in once, so nothing jumps around.
                measured = end
                hiddenCopyCount = copies
                shrunkOriginalCount = originalsDone
                libraryVideoBytes = allBytes
                publish(collected.sorted { $0.bytes > $1.bytes })
            }
        }

        cache = nextCache
        loadedToken = token
        total = count
        measured = count
        hiddenCopyCount = copies
        shrunkOriginalCount = originalsDone
        libraryVideoBytes = allBytes
        publish(collected.sorted { $0.bytes > $1.bytes })
        hasLoaded = true
        startProbing()
    }

    /// Reads `ShrinkTraits` one video at a time, largest first, publishing in small batches. Results are kept
    /// until the asset changes.
    private func startProbing() {
        probeTask?.cancel()
        traits = traits.filter { cache[$0.key] != nil }
        let ids = items.prefix(Self.probeLimit).map(\.id).filter { traits[$0] == nil }
        guard !ids.isEmpty else {
            isProbing = false
            return
        }
        isProbing = true
        probeTask = Task(priority: .utility) { [weak self] in
            var pending: [String: ShrinkTraits] = [:]
            for (offset, id) in ids.enumerated() {
                if Task.isCancelled { return }
                pending[id] = await ShrinkTraits.probe(assetID: id)
                if pending.count >= 12 || offset == ids.count - 1 {
                    self?.traits.merge(pending) { _, new in new }
                    pending = [:]
                }
            }
            self?.isProbing = false
        }
    }

    /// `items` filtered and sorted, memoized until the items, traits or choice change.
    func list(sort: ShrinkSort, filter: ShrinkFilter) -> [ShrinkVideoItem] {
        // Read the observed properties on every call, so views keep tracking them even on a memo hit.
        let current = items
        let currentTraits = filter.needsTraits ? traits : [:]
        let key = "\(sort.rawValue)|\(filter.rawValue)|\(itemsVersion)|\(currentTraits.count)"
        if let memo = listMemo, memo.key == key { return memo.list }
        let source = filter == .all ? current : current.filter { filter.matches($0, traits: currentTraits[$0.id]) }
        let list = sort == .size ? source : sort.sorted(source)
        listMemo = (key, list)
        return list
    }

    /// Whether `id` is known to be only in iCloud.
    func needsDownload(_ id: String) -> Bool {
        traits[id]?.isLocal == false
    }

    /// Takes a video out of the lists right after it was shrunk (the next refresh agrees through the store).
    func markShrunk(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        shrunkOriginalCount += 1
        publish(items.filter { $0.id != id })
    }

    func item(withID id: String) -> ShrinkVideoItem? {
        items.first { $0.id == id }
    }

    /// Whether everything worth shrinking is done (or there was nothing to begin with).
    var isAllTidy: Bool {
        hasLoaded && potentialSavings < Self.minimumCardSaving
    }

    private func publish(_ list: [ShrinkVideoItem]) {
        items = list
        itemsVersion &+= 1
        var savings: Int64 = 0
        var withSaving = 0
        var big = 0
        for item in list {
            savings += item.estimatedSaving
            if item.estimatedSaving > 0 { withSaving += 1 }
            if item.isBigWin { big += 1 }
        }
        potentialSavings = savings
        savingCount = withSaving
        bigWinCount = big
        biggestWins = Array(
            list.filter { $0.estimatedSaving >= Self.minimumCardSaving }
                .sorted { $0.estimatedSaving > $1.estimatedSaving }
                .prefix(Self.biggestWinsLimit)
        )
        let monthAgo = Date().addingTimeInterval(-30 * 24 * 3600)
        recent = Array(
            list.filter { ($0.date ?? .distantPast) >= monthAgo && $0.estimatedSaving >= Self.minimumCardSaving }
                .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                .prefix(10)
        )
    }

    private func reset() {
        generation &+= 1
        probeTask?.cancel()
        probeTask = nil
        isProbing = false
        traits = [:]
        isLoading = false
        items = []
        cache = [:]
        loadedToken = nil
        total = 0
        measured = 0
        hiddenCopyCount = 0
        shrunkOriginalCount = 0
        libraryVideoBytes = 0
        publish([])
        hasLoaded = false
    }
}
