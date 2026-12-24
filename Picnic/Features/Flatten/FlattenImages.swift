import Photos
import SwiftUI
import UIKit

/// Which side of an edit to show.
enum FlattenSide: String, CaseIterable, Identifiable {
    case edited, original

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edited: return "Edited"
        case .original: return "Original"
        }
    }

    var version: PHImageRequestOptionsVersion {
        switch self {
        case .edited: return .current
        case .original: return .original
        }
    }
}

/// Loads one version of a photo: the edit (`.current`) or the untouched original (`.original`).
enum FlattenImageLoader {
    static func image(
        assetID: String,
        side: FlattenSide,
        targetSize: CGSize,
        contentMode: PHImageContentMode
    ) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.version = side.version
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            let once = ImageResumeOnce(continuation)
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: contentMode, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                if !degraded {
                    once.resume(image)
                }
            }
        }
    }
}

/// A photo-library image showing the edit or the original.
struct FlattenVersionImage: View {
    let assetID: String
    let side: FlattenSide
    var pointSize: CGSize
    var contentMode: ContentMode = .fill

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var loadedKey: String?

    private var key: String { "\(assetID)|\(side.rawValue)" }

    var body: some View {
        ZStack {
            PicnicColor.surface
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if loadedKey == key {
                Image(systemName: "photo")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .task(id: key) {
            // Never show one side under the other side's label while it loads.
            if loadedKey != key { image = nil }
            let pixels = CGSize(width: pointSize.width * displayScale, height: pointSize.height * displayScale)
            let mode: PHImageContentMode = contentMode == .fill ? .aspectFill : .aspectFit
            let loaded = await FlattenImageLoader.image(assetID: assetID, side: side, targetSize: pixels, contentMode: mode)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                image = loaded
                loadedKey = key
            }
        }
        .accessibilityHidden(true)
    }
}

private final class ImageResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?

    init(_ continuation: CheckedContinuation<UIImage?, Never>) {
        self.continuation = continuation
    }

    func resume(_ image: UIImage?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: image)
    }
}
