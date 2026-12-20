import SwiftUI

/// Photos albums list. Each album opens a deck (DeckSource.album).
/// Stub: replace the placeholder with the real feature.
struct AlbumsView: View {
    var body: some View {
        FeaturePlaceholder(title: "Albums", systemImage: "rectangle.stack")
            .picnicBackground()
            .navigationTitle("Albums")
    }
}

#Preview {
    NavigationStack { AlbumsView() }
        .preferredColorScheme(.dark)
}
