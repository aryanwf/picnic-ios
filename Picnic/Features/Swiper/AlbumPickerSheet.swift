import Photos
import SwiftUI

/// Sort the current photo into a Photos album: recent albums as chips, every editable album in a list,
/// and "New album". Calls `onAdded` with the album title after a successful add.
struct AlbumPickerSheet: View {
    let assetID: String
    var onAdded: (String) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(PhotoLibraryService.self) private var photos
    @AppStorage("swiper.recentAlbumIDs") private var recentIDsRaw = ""

    @State private var albums: [PhotoAlbum] = []
    @State private var isLoading = true
    @State private var newAlbumName = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    private var recentIDs: [String] {
        recentIDsRaw.split(separator: "\n").map(String.init)
    }

    private var recentAlbums: [PhotoAlbum] {
        let byID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return recentIDs.compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.sm) {
                        TextField("New album", text: $newAlbumName)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .onSubmit(createAlbum)
                        Button("Create", action: createAlbum)
                            .buttonStyle(.picnicChip(selected: !trimmedName.isEmpty))
                            .disabled(trimmedName.isEmpty || isWorking)
                    }
                    .listRowBackground(PicnicColor.surfaceGlass)
                }

                if !recentAlbums.isEmpty {
                    Section("Recent") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.xs) {
                                ForEach(recentAlbums) { album in
                                    Button(album.title) { add(to: album) }
                                        .buttonStyle(.picnicChip)
                                        .disabled(isWorking)
                                }
                            }
                            .padding(.vertical, Spacing.xxs)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowBackground(Color.clear)
                    }
                }

                Section("Albums") {
                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                    } else if albums.isEmpty {
                        Text("No albums yet. Create one above.")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(albums) { album in
                            Button {
                                add(to: album)
                            } label: {
                                HStack {
                                    Image(systemName: "rectangle.stack")
                                        .foregroundStyle(PicnicColor.album)
                                    Text(album.title)
                                        .foregroundStyle(PicnicColor.textPrimary)
                                    Spacer()
                                    Text("\(album.assetCount)")
                                        .font(PicnicFont.footnote.monospacedDigit())
                                        .foregroundStyle(PicnicColor.textSecondary)
                                }
                            }
                            .disabled(isWorking)
                            .listRowBackground(PicnicColor.surfaceGlass)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PicnicColor.bg.ignoresSafeArea())
            .navigationTitle("Add to album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    }
                }
            }
            .alert("Couldn't add to album", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task {
            await loadAlbums()
        }
    }

    private var trimmedName: String {
        newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadAlbums() async {
        isLoading = true
        let loaded = await photos.loadAlbums()
        let ids = loaded.map { $0.id }
        let editable: Set<String> = await Task.detached(priority: .userInitiated) { () -> Set<String> in
            var result = Set<String>()
            let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: ids, options: nil)
            collections.enumerateObjects { collection, _, _ in
                if collection.canPerform(.addContent) {
                    result.insert(collection.localIdentifier)
                }
            }
            return result
        }.value
        albums = loaded
            .filter { editable.contains($0.id) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        isLoading = false
    }

    private func add(to album: PhotoAlbum) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do {
                try await photos.addAssets(withIDs: [assetID], toAlbumID: album.id)
                remember(album.id)
                Haptics.success()
                isWorking = false
                onAdded(album.title)
                dismiss()
            } catch {
                isWorking = false
                Haptics.error()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func createAlbum() {
        let name = trimmedName
        guard !name.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            do {
                let albumID = try await photos.createAlbum(named: name)
                try await photos.addAssets(withIDs: [assetID], toAlbumID: albumID)
                remember(albumID)
                Haptics.success()
                isWorking = false
                onAdded(name)
                dismiss()
            } catch {
                isWorking = false
                Haptics.error()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func remember(_ albumID: String) {
        var ids = recentIDs.filter { $0 != albumID }
        ids.insert(albumID, at: 0)
        recentIDsRaw = ids.prefix(6).joined(separator: "\n")
    }
}
