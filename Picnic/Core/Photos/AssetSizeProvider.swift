import Foundation
import Observation
import Photos

/// What deleting an asset would free, and what it is made of.
struct AssetSize: Equatable {
    var bytes: Int64
    /// A Live Photo: the total includes the paired video.
    var isLivePhoto: Bool = false
    /// Edited: the total includes the original and the rendered copy.
    var isEdited: Bool = false

    /// "4.2 MB"
    var text: String { ByteFormatter.string(bytes) }

    /// The subtle suffix for the size pill ("Live", "Edited", "Live · Edited").
    var hint: String? {
        let parts = [isLivePhoto ? "Live" : nil, isEdited ? "Edited" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// For VoiceOver ("4.2 megabytes, including the Live Photo video").
    var spokenText: String {
        var text = ByteFormatter.spoken(bytes)
        if isLivePhoto && isEdited {
            text += ", including the Live Photo video and the original"
        } else if isLivePhoto {
            text += ", including the Live Photo video"
        } else if isEdited {
            text += ", including the original"
        }
        return text
    }
}

/// Computes asset sizes off the main thread and caches them by asset ID, so the swiper and thumbnails
/// can show sizes without blocking. Read `size(for:)` in a view body (it is observable), and call
/// `prefetch` for assets about to appear.
@MainActor
@Observable
final class AssetSizeProvider {
    static let shared = AssetSizeProvider()

    private(set) var sizes: [String: AssetSize] = [:]

    @ObservationIgnored private var inFlight: [String: Task<AssetSize, Never>] = [:]
    @ObservationIgnored private var resolvingIDs: Set<String> = []
    @ObservationIgnored private var insertionOrder: [String] = []
    private static let capacity = 4000

    /// The cached size, or nil until it has been computed.
    func size(for assetID: String) -> AssetSize? {
        sizes[assetID]
    }

    /// The size of `asset`, computed once on a background thread and then served from the cache.
    @discardableResult
    func size(of asset: PHAsset) async -> AssetSize {
        let id = asset.localIdentifier
        if let known = sizes[id] { return known }
        if let running = inFlight[id] { return await running.value }
        let task = Task.detached(priority: .utility) { () -> AssetSize in
            PhotoLibraryService.sizeInfo(of: asset)
        }
        inFlight[id] = task
        let result = await task.value
        inFlight[id] = nil
        store(result, for: id)
        return result
    }

    /// Starts computing sizes for assets that are about to be shown.
    func prefetch(_ assets: [PHAsset]) {
        for asset in assets {
            let id = asset.localIdentifier
            guard sizes[id] == nil, inFlight[id] == nil else { continue }
            Task { [weak self] in
                _ = await self?.size(of: asset)
            }
        }
    }

    /// Like `prefetch(_:)` for views that only know asset IDs. The assets are fetched off the main thread.
    func prefetch(ids: [String]) {
        let missing = ids.filter { sizes[$0] == nil && inFlight[$0] == nil && !resolvingIDs.contains($0) }
        guard !missing.isEmpty else { return }
        resolvingIDs.formUnion(missing)
        Task { [weak self] in
            let assets = await Task.detached(priority: .utility) { () -> [PHAsset] in
                var found: [PHAsset] = []
                PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil).enumerateObjects { asset, _, _ in
                    found.append(asset)
                }
                return found
            }.value
            guard let self else { return }
            self.resolvingIDs.subtract(missing)
            self.prefetch(assets)
        }
    }

    private func store(_ size: AssetSize, for id: String) {
        if sizes[id] == nil {
            insertionOrder.append(id)
        }
        sizes[id] = size
        if insertionOrder.count > Self.capacity {
            let overflow = insertionOrder.prefix(insertionOrder.count - Self.capacity + Self.capacity / 4)
            for old in overflow {
                sizes[old] = nil
            }
            insertionOrder.removeFirst(overflow.count)
        }
    }
}
