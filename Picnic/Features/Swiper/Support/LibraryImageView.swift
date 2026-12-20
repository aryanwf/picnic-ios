import Photos
import SwiftUI
import UIKit

/// A photo-library image loaded by asset ID through `PhotoLibraryService` (grids, compare tiles, thumbnails).
/// `pointSize` is the on-screen size in points; it is converted to pixels with the display scale.
/// Place it in a sized, clipped container when using `.fill`.
struct LibraryImageView: View {
    let assetID: String
    var pointSize: CGSize
    var contentMode: ContentMode = .fill
    var placeholder: Color = PicnicColor.surface

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            placeholder
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            }
        }
        .task(id: assetID) {
            let pixels = CGSize(width: pointSize.width * displayScale, height: pointSize.height * displayScale)
            let mode: PHImageContentMode = contentMode == .fill ? .aspectFill : .aspectFit
            let loaded = await photos.image(forAssetID: assetID, targetSize: pixels, contentMode: mode)
            withAnimation(.easeOut(duration: 0.15)) {
                image = loaded
            }
        }
        .accessibilityHidden(true)
    }
}

/// Wraps a `PHAsset` so it can drive `.sheet(item:)` / `.fullScreenCover(item:)`.
struct SwiperAssetItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}
