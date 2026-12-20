import Photos
import SwiftUI
import UIKit

/// A square-ish photo thumbnail loaded from PhotoKit by asset ID. Used by Memory Map, Keepsake, Rewind and Video Shrink.
struct CreativeThumbnail: View {
    let assetID: String
    var cornerRadius: CGFloat = Radius.sm
    /// Longest side in points, used to pick the request size.
    var pointSize: CGFloat = 120

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(PicnicColor.surface)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: assetID) {
                let pixels = pointSize * max(displayScale, 1)
                let loaded = await photos.image(forAssetID: assetID, targetSize: CGSize(width: pixels, height: pixels))
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
            }
            .accessibilityHidden(true)
    }
}
