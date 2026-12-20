import Photos
import SwiftUI

/// A system smart album shown in Explore (Videos, Selfies, Live Photos...). Opens as an album deck.
struct ExploreSmartAlbum: Identifiable, Hashable {
    let id: String
    let title: String
    let systemImage: String
    let count: Int
    let coverID: String?

    private static let catalog: [(PHAssetCollectionSubtype, String, String)] = [
        (.smartAlbumVideos, "Videos", "video"),
        (.smartAlbumLivePhotos, "Live Photos", "livephoto"),
        (.smartAlbumSelfPortraits, "Selfies", "person.crop.square"),
        (.smartAlbumBursts, "Bursts", "square.stack.3d.down.right"),
        (.smartAlbumAnimated, "Animated", "sparkles.tv"),
        (.smartAlbumPanoramas, "Panoramas", "pano"),
        (.smartAlbumSlomoVideos, "Slo-mo", "slowmo"),
        (.smartAlbumLongExposures, "Long exposures", "camera.aperture"),
        (.smartAlbumFavorites, "Favorites", "heart"),
        (.smartAlbumRecentlyAdded, "Recently added", "clock")
    ]

    /// Resolves the catalog off the main thread. Empty albums are skipped.
    static func load() async -> [ExploreSmartAlbum] {
        await Task.detached(priority: .utility) { () -> [ExploreSmartAlbum] in
            let countOptions = PhotoLibraryService.makeOptions()
            let coverOptions = PhotoLibraryService.makeOptions(ascending: false, limit: 1)
            var result: [ExploreSmartAlbum] = []
            for (subtype, title, symbol) in catalog {
                guard let collection = PHAssetCollection.fetchAssetCollections(
                    with: .smartAlbum, subtype: subtype, options: nil
                ).firstObject else { continue }
                let count = PHAsset.fetchAssets(in: collection, options: countOptions).count
                guard count > 0 else { continue }
                let cover = PHAsset.fetchAssets(in: collection, options: coverOptions).firstObject?.localIdentifier
                result.append(ExploreSmartAlbum(
                    id: collection.localIdentifier,
                    title: title,
                    systemImage: symbol,
                    count: count,
                    coverID: cover
                ))
            }
            return result
        }.value
    }
}

/// Row for a smart album.
struct ExploreSmartAlbumRow: View {
    let album: ExploreSmartAlbum

    var body: some View {
        HStack(spacing: Spacing.sm) {
            TabAssetThumbnail(assetID: album.coverID, cornerRadius: 10)
                .frame(width: 48, height: 48)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: album.systemImage)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(PicnicColor.lime))
                        .offset(x: 5, y: 5)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Text("\(album.count) items")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer()
            Image(systemName: "play.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(PicnicColor.lime)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
