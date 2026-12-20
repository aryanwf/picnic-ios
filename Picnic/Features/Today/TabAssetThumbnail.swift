import Photos
import SwiftUI
import UIKit

/// A square-ish photo thumbnail loaded from PhotoKit, filling its frame.
struct TabAssetThumbnail: View {
    let assetID: String?
    var cornerRadius: CGFloat = Radius.sm

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                PicnicColor.surface
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .transition(.opacity)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: max(12, min(size.width, size.height) * 0.25)))
                        .foregroundStyle(PicnicColor.textTertiary)
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: "\(assetID ?? "-")@\(Int(size.width))x\(Int(size.height))") {
                await load(size: size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private func load(size: CGSize) async {
        guard let assetID, size.width > 1, size.height > 1 else {
            image = nil
            return
        }
        let target = CGSize(width: size.width * displayScale, height: size.height * displayScale)
        let loaded = await photos.image(forAssetID: assetID, targetSize: target)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            image = loaded
        }
    }
}

/// Three thumbnails fanned out like stacked polaroids (deck tiles).
struct TabPolaroidStack: View {
    let assetIDs: [String]
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            ForEach(Array(assetIDs.prefix(3).enumerated().reversed()), id: \.offset) { index, id in
                TabAssetThumbnail(assetID: id, cornerRadius: 8)
                    .frame(width: size, height: size)
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PicnicColor.offWhite))
                    .rotationEffect(.degrees(Double(index) * 7 - 7))
                    .offset(x: CGFloat(index) * size * 0.18, y: CGFloat(index) * -3)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            }
            if assetIDs.isEmpty {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(PicnicColor.surfaceGlass)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size * 1.5, height: size * 1.2)
    }
}
