import Photos
import SwiftUI
import UIKit

/// A square photo thumbnail loaded from PhotoKit by asset ID. Used by Smart Stacks, Best Shot, Search and People.
struct SmartThumbnail: View {
    let assetID: String
    var cornerRadius: CGFloat = Radius.sm
    /// Point size hint for the request (the view itself fills its frame).
    var side: CGFloat = 160
    /// Adds a small size caption in the bottom-leading corner.
    var showsSize: Bool = false

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Rectangle().fill(PicnicColor.surfaceGlass)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if showsSize {
                    AssetSizeCaption(assetID: assetID)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: assetID) {
                let pixels = side * displayScale
                let loaded = await photos.image(forAssetID: assetID, targetSize: CGSize(width: pixels, height: pixels))
                withPicnicAnimation(Motion.smooth) { image = loaded }
            }
            .accessibilityHidden(true)
    }
}

/// A tiny size caption for thumbnails ("4.2 MB"), read from `AssetSizeProvider` and requested on appear.
/// It stays invisible until the size is known, and when Show file sizes is off.
struct AssetSizeCaption: View {
    enum Style {
        /// A dark capsule to overlay on an image.
        case badge
        /// Plain secondary text, for under a thumbnail.
        case plain
    }

    let assetID: String
    var style: Style = .badge

    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    var body: some View {
        let bytes = AssetSizeProvider.shared.size(for: assetID)?.bytes ?? 0
        label(bytes > 0 ? ByteFormatter.string(bytes) : "— MB")
            .opacity(showFileSizes && bytes > 0 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: showFileSizes ? assetID : "") {
                guard showFileSizes else { return }
                AssetSizeProvider.shared.prefetch(ids: [assetID])
            }
    }

    @ViewBuilder
    private func label(_ text: String) -> some View {
        switch style {
        case .badge:
            Text(text)
                .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .padding(5)
        case .plain:
            Text(text)
                .font(PicnicFont.ui(10, weight: .medium, relativeTo: .caption2))
                .monospacedDigit()
                .foregroundStyle(PicnicColor.textTertiary)
                .lineLimit(1)
        }
    }
}

/// A face crop from a photo. `boundingBox` is the stored Vision box (normalized x, y, w, h with origin bottom-left).
struct SmartFaceCrop: View {
    let assetID: String
    let boundingBox: [Double]

    @Environment(PhotoLibraryService.self) private var photos
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    ZStack {
                        Rectangle().fill(PicnicColor.surfaceGlass)
                        Image(systemName: "person.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(PicnicColor.textTertiary)
                    }
                }
            }
            .clipShape(Circle())
            .task(id: assetID) {
                guard let full = await photos.image(
                    forAssetID: assetID,
                    targetSize: CGSize(width: 900, height: 900),
                    contentMode: .aspectFit
                ) else { return }
                let cropped = Self.crop(full, box: boundingBox) ?? full
                withPicnicAnimation(Motion.smooth) { image = cropped }
            }
            .accessibilityHidden(true)
    }

    private static func crop(_ image: UIImage, box: [Double]) -> UIImage? {
        guard box.count == 4 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale), format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)))
        }
        guard let cg = source.cgImage else { return nil }
        let normalized = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
        // Square-ish crop with breathing room around the face.
        let side = max(normalized.width * CGFloat(cg.width), normalized.height * CGFloat(cg.height))
        let square = CGRect(
            x: normalized.midX * CGFloat(cg.width) - side / 2,
            y: (1 - normalized.midY) * CGFloat(cg.height) - side / 2,
            width: side,
            height: side
        )
        let padded = square.insetBy(dx: -side * 0.3, dy: -side * 0.3)
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            .integral
        guard padded.width >= 8, padded.height >= 8, let result = cg.cropping(to: padded) else { return nil }
        return UIImage(cgImage: result)
    }
}
