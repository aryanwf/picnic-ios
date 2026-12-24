import Photos
import SwiftUI
import UIKit

/// A thumbnail that asks PhotoKit for a quick low-quality image first and a sharper one after (opportunistic),
/// never downloads from iCloud, and cancels its request as soon as the cell scrolls off screen.
struct StorageThumbnail: View {
    let asset: PHAsset?
    var cornerRadius: CGFloat = Radius.sm

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Rectangle().fill(PicnicColor.surfaceGlass)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: "\(asset?.localIdentifier ?? "-")@\(Int(size.width))") {
                await load(size: size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private func load(size: CGSize) async {
        guard let asset, size.width > 1, size.height > 1 else {
            image = nil
            return
        }
        let target = CGSize(width: size.width * displayScale, height: size.height * displayScale)
        for await next in Self.images(for: asset, targetSize: target, manager: photos.imageManager) {
            if Task.isCancelled { return }
            image = next
        }
    }

    /// Every image PhotoKit delivers for one request. Ending the stream (the task is cancelled when the view goes
    /// away) cancels the request.
    static func images(for asset: PHAsset, targetSize: CGSize, manager: PHImageManager) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            options.isSynchronous = false
            let requestID = manager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                if let image {
                    continuation.yield(image)
                }
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                let cancelled = (info?[PHImageCancelledKey] as? NSNumber)?.boolValue ?? false
                let failed = info?[PHImageErrorKey] != nil
                if !degraded || cancelled || failed {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in
                manager.cancelImageRequest(requestID)
            }
        }
    }
}

/// A grid of assets with the bytes each adds to a category. The `PHAsset`s are fetched off the main thread in
/// one batch per page. Pass `onSelect` to make the cells tappable.
struct StorageAssetGrid: View {
    let items: [StorageItem]
    var minimumCell: CGFloat = 96
    var onSelect: ((Int) -> Void)?

    @State private var assets: [String: PHAsset] = [:]

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: minimumCell), spacing: Spacing.xxs)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.xxs) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                cell(item, index: index)
            }
        }
        .task(id: "\(items.count)|\(items.first?.id ?? "")|\(items.last?.id ?? "")") {
            await loadAssets()
        }
    }

    @ViewBuilder
    private func cell(_ item: StorageItem, index: Int) -> some View {
        let tile = Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { StorageThumbnail(asset: assets[item.id], cornerRadius: 8) }
            .overlay(alignment: .bottomLeading) { sizeBadge(item.bytes) }
            .overlay(alignment: .topTrailing) { kindBadge(assets[item.id]) }
            .contentShape(Rectangle())
        if let onSelect {
            Button {
                Haptics.selection()
                onSelect(index)
            } label: {
                tile
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(for: item))
            .accessibilityHint("Opens these in the swiper, starting here.")
            .accessibilityAddTraits(.isButton)
        } else {
            tile
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(for: item))
        }
    }

    private func sizeBadge(_ bytes: Int64) -> some View {
        Text(ByteFormatter.string(bytes))
            .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.5)))
            .padding(5)
    }

    @ViewBuilder
    private func kindBadge(_ asset: PHAsset?) -> some View {
        if let symbol = Self.kindSymbol(asset) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(4)
                .background(Circle().fill(Color.black.opacity(0.45)))
                .padding(5)
        }
    }

    private static func kindSymbol(_ asset: PHAsset?) -> String? {
        guard let asset else { return nil }
        if asset.mediaType == .video { return "video.fill" }
        if asset.mediaSubtypes.contains(.photoLive) { return "livephoto" }
        return nil
    }

    private func accessibilityLabel(for item: StorageItem) -> String {
        var parts: [String] = []
        if let asset = assets[item.id] {
            if asset.mediaType == .video {
                parts.append("Video")
            } else if asset.mediaSubtypes.contains(.photoLive) {
                parts.append("Live Photo")
            } else if asset.mediaSubtypes.contains(.photoScreenshot) {
                parts.append("Screenshot")
            } else {
                parts.append("Photo")
            }
            if let date = asset.creationDate {
                parts.append(date.formatted(date: .abbreviated, time: .omitted))
            }
        } else {
            parts.append("Item")
        }
        parts.append(ByteFormatter.spoken(item.bytes))
        return parts.joined(separator: ", ")
    }

    private func loadAssets() async {
        let missing = items.map(\.id).filter { assets[$0] == nil }
        guard !missing.isEmpty else { return }
        let found = await Task.detached(priority: .userInitiated) { () -> [String: PHAsset] in
            let options = PHFetchOptions()
            options.includeAllBurstAssets = true
            options.includeHiddenAssets = false
            var map: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: missing, options: options).enumerateObjects { asset, _, _ in
                map[asset.localIdentifier] = asset
            }
            return map
        }.value
        if Task.isCancelled { return }
        assets.merge(found) { _, new in new }
    }
}
