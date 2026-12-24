import Foundation
import Photos

/// Measures the whole library by resource type, off the main thread, and keeps the results on disk.
///
/// - Each asset is measured once from its `PHAssetResource` metadata (`StorageResourceReader`) and cached with
///   its modification date. A refresh re-reads only new assets, assets whose modification date changed, and
///   assets PhotoKit's persistent change history reports as updated since the cached change token.
/// - When the change token hasn't moved since a complete run (with full access), a refresh does nothing.
/// - Runs never overlap: a second caller waits for the running one and then starts its own pass, which is cheap
///   because everything it needs is cached by then.
actor StorageMeasurer {
    static let shared = StorageMeasurer()

    /// Bump when `StorageEntry` or `StorageCategory` change meaning, so old caches are ignored.
    static let cacheVersion = 1

    enum Phase: Equatable, Sendable {
        /// Comparing the library with the cache.
        case checking
        /// Reading resources. `done` includes assets that came from the cache.
        case measuring(done: Int, total: Int)
    }

    private struct CacheFile: Codable {
        var version: Int
        var token: Data?
        var limited: Bool
        var complete: Bool
        var entries: [StorageEntry]
    }

    private var entries: [String: StorageEntry] = [:]
    private var tokenData: Data?
    private var cacheWasLimited = false
    private var cacheIsComplete = false
    private var loadedFromDisk = false
    private var running: Task<StorageSummary?, Never>?

    /// Assets read per batch, between progress reports.
    private static let batchSize = 240
    /// Parallel readers per batch.
    private static let lanes = 4
    /// Newly measured assets between intermediate saves, so a long first run isn't lost if the app quits.
    private static let saveInterval = 5000

    private static var cacheURL: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return base
            .appendingPathComponent("StorageBreakdown", isDirectory: true)
            .appendingPathComponent("entries-v\(cacheVersion).json")
    }

    // MARK: Reading

    /// The breakdown from the last complete run on disk, without touching the library.
    func cachedSummary() -> StorageSummary? {
        loadFromDiskIfNeeded()
        guard !entries.isEmpty, cacheIsComplete else { return nil }
        return StorageSummary.make(from: entries, isLimited: cacheWasLimited)
    }

    /// The assets with bytes in `category`, largest first, with the bytes they add to it.
    func items(in category: StorageCategory) -> [StorageItem] {
        loadFromDiskIfNeeded()
        var items: [StorageItem] = []
        for entry in entries.values {
            let bytes = entry.bytes(in: category)
            if bytes > 0 {
                items.append(StorageItem(id: entry.id, bytes: bytes))
            }
        }
        return items.sorted { $0.bytes > $1.bytes || ($0.bytes == $1.bytes && $0.id < $1.id) }
    }

    // MARK: Measuring

    /// Brings the cache up to date with the library and returns the new breakdown (nil if nothing could be read).
    func refresh(isLimited: Bool, progress: @escaping @Sendable (Phase) async -> Void) async -> StorageSummary? {
        while let current = running {
            _ = await current.value
        }
        let task = Task<StorageSummary?, Never>(priority: .utility) {
            let result = await self.run(isLimited: isLimited, progress: progress)
            await self.finishRun()
            return result
        }
        running = task
        return await task.value
    }

    /// Cleared by the run itself, before its value is delivered, so a waiting caller always sees it gone.
    private func finishRun() {
        running = nil
    }

    private func run(isLimited: Bool, progress: @escaping @Sendable (Phase) async -> Void) async -> StorageSummary? {
        loadFromDiskIfNeeded()
        let library = PHPhotoLibrary.shared()
        let startToken = library.currentChangeToken
        var storedToken: PHPersistentChangeToken?
        if let tokenData {
            storedToken = try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: tokenData)
        }

        // With limited access the visible set can change without a library change, so always re-enumerate then.
        if let storedToken, storedToken.isEqual(startToken), cacheIsComplete, !entries.isEmpty,
           !isLimited, !cacheWasLimited {
            return StorageSummary.make(from: entries, isLimited: false)
        }

        await progress(.checking)
        let updated = Self.updatedIdentifiers(in: library, since: storedToken, current: startToken)

        let fetch = PHAsset.fetchAssets(with: Self.fetchOptions())
        let total = fetch.count
        var next: [String: StorageEntry] = [:]
        next.reserveCapacity(total)
        var pending: [Int] = []
        var index = 0
        while index < total {
            let end = min(index + 500, total)
            let range = index..<end
            autoreleasepool {
                let assets = fetch.objects(at: IndexSet(integersIn: range))
                for (offset, asset) in assets.enumerated() {
                    let id = asset.localIdentifier
                    if let cached = entries[id],
                       cached.modified == StorageEntry.stamp(asset.modificationDate),
                       !updated.contains(id) {
                        next[id] = cached
                    } else {
                        pending.append(range.lowerBound + offset)
                    }
                }
            }
            index = end
        }

        let reused = next.count
        var measured = 0
        var sinceSave = 0
        if !pending.isEmpty {
            await progress(.measuring(done: reused, total: total))
        }
        var cursor = 0
        while cursor < pending.count {
            let end = min(cursor + Self.batchSize, pending.count)
            var indexes = IndexSet()
            for position in pending[cursor..<end] {
                indexes.insert(position)
            }
            let assets = fetch.objects(at: indexes)
            let results = await Self.measure(assets)
            for entry in results {
                next[entry.id] = entry
            }
            measured += results.count
            sinceSave += results.count
            cursor = end
            if sinceSave >= Self.saveInterval {
                sinceSave = 0
                save(next, token: startToken, limited: isLimited, complete: false)
            }
            await progress(.measuring(done: min(total, reused + measured), total: total))
        }

        var tokenMoved = true
        if let storedToken {
            tokenMoved = !storedToken.isEqual(startToken)
        }
        let changed: Bool = measured > 0 || next.count != entries.count || !cacheIsComplete
            || tokenMoved || cacheWasLimited != isLimited
        entries = next
        tokenData = Self.archive(startToken)
        cacheWasLimited = isLimited
        cacheIsComplete = true
        if changed {
            save(next, token: startToken, limited: isLimited, complete: true)
        }
        return StorageSummary.make(from: next, isLimited: isLimited)
    }

    /// Assets PhotoKit reports as updated since `stored`. Empty when there's no token or the history is gone, in
    /// which case modification dates alone decide what to re-measure.
    private static func updatedIdentifiers(
        in library: PHPhotoLibrary,
        since stored: PHPersistentChangeToken?,
        current: PHPersistentChangeToken
    ) -> Set<String> {
        guard let stored, !stored.isEqual(current) else { return [] }
        guard let changes = try? library.fetchPersistentChanges(since: stored) else { return [] }
        var updated: Set<String> = []
        for change in changes {
            if let details = try? change.changeDetails(for: .asset) {
                updated.formUnion(details.updatedLocalIdentifiers)
            }
        }
        return updated
    }

    /// Reads a batch on a few parallel tasks. Only metadata: no image or video data is loaded.
    private static func measure(_ assets: [PHAsset]) async -> [StorageEntry] {
        guard !assets.isEmpty else { return [] }
        let chunk = max(1, (assets.count + lanes - 1) / lanes)
        return await withTaskGroup(of: [StorageEntry].self) { group in
            var start = 0
            while start < assets.count {
                let slice = Array(assets[start..<min(start + chunk, assets.count)])
                group.addTask(priority: .utility) {
                    slice.map { asset in
                        autoreleasepool { StorageResourceReader.measure(asset) }
                    }
                }
                start += chunk
            }
            var all: [StorageEntry] = []
            all.reserveCapacity(assets.count)
            for await part in group {
                all.append(contentsOf: part)
            }
            return all
        }
    }

    /// Photos and videos, every burst frame included (the extras are a category), hidden items left out.
    private static func fetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        let types = [PHAssetMediaType.image, PHAssetMediaType.video].map { NSNumber(value: $0.rawValue) }
        options.predicate = NSPredicate(format: "mediaType IN %@", types)
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = false
        return options
    }

    // MARK: Disk

    private func loadFromDiskIfNeeded() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        guard let url = Self.cacheURL,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(CacheFile.self, from: data),
              file.version == Self.cacheVersion else { return }
        var map: [String: StorageEntry] = [:]
        map.reserveCapacity(file.entries.count)
        for entry in file.entries where entry.bytes.count == StorageCategory.count {
            map[entry.id] = entry
        }
        entries = map
        tokenData = file.token
        cacheWasLimited = file.limited
        cacheIsComplete = file.complete
    }

    private func save(_ map: [String: StorageEntry], token: PHPersistentChangeToken, limited: Bool, complete: Bool) {
        guard let url = Self.cacheURL else { return }
        let file = CacheFile(
            version: Self.cacheVersion,
            token: Self.archive(token),
            limited: limited,
            complete: complete,
            entries: Array(map.values)
        )
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(file)
            try data.write(to: url, options: .atomic)
        } catch {
            // The cache is only a speed-up: the next run measures again.
        }
    }

    private static func archive(_ token: PHPersistentChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }
}
