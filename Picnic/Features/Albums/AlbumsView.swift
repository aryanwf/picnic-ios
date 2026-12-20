import Photos
import SwiftUI

/// Album cover asset IDs, loaded off the main thread.
enum AlbumCovers {
    static func load(albumIDs: [String]) async -> [String: String] {
        await Task.detached(priority: .utility) { () -> [String: String] in
            var covers: [String: String] = [:]
            let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIDs, options: nil)
            let options = PhotoLibraryService.makeOptions(ascending: false, limit: 1)
            collections.enumerateObjects { collection, _, _ in
                if let asset = PHAsset.fetchAssets(in: collection, options: options).firstObject {
                    covers[collection.localIdentifier] = asset.localIdentifier
                }
            }
            return covers
        }.value
    }
}

/// Photos albums list. Each album opens a deck (`DeckSource.album`).
struct AlbumsView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos

    @State private var albums: [PhotoAlbum] = []
    @State private var covers: [String: String] = [:]
    @State private var isLoading = true
    @State private var query = ""

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var filtered: [PhotoAlbum] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return albums }
        return albums.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ScrollView {
            if isLoading && albums.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.xxl)
            } else if albums.isEmpty {
                FeaturePlaceholder(title: "No albums", systemImage: "rectangle.stack", message: "Albums you make in Photos show up here.")
                    .padding(.top, Spacing.xl)
            } else {
                LazyVGrid(columns: columns, spacing: Spacing.md) {
                    ForEach(filtered) { album in
                        Button {
                            appState.openDeck(.album(id: album.id, title: album.title))
                        } label: {
                            AlbumTile(album: album, coverID: covers[album.id])
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
        }
        .searchable(text: $query, prompt: "Find an album")
        .picnicBackground()
        .navigationTitle("Albums")
        .task(id: photos.changeToken) {
            isLoading = true
            let loaded = await photos.loadAlbums()
            albums = loaded.sorted { $0.assetCount > $1.assetCount }
            covers = await AlbumCovers.load(albumIDs: loaded.map(\.id))
            isLoading = false
        }
    }
}

/// Album cover + title + count.
struct AlbumTile: View {
    let album: PhotoAlbum
    let coverID: String?
    var width: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TabAssetThumbnail(assetID: coverID, cornerRadius: Radius.md)
                .aspectRatio(1, contentMode: .fit)
            Text(album.title)
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.textPrimary)
                .lineLimit(1)
            Text("\(album.assetCount) items")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { AlbumsView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .preferredColorScheme(.dark)
}
