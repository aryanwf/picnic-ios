import SwiftUI

/// Semantic search & Swipe by vibe (spec N3): Vision labels + OCR, vibe chips, results open a deck.
/// Stub: replace the placeholder with the real feature.
struct SearchView: View {
    var body: some View {
        FeaturePlaceholder(title: "Search", systemImage: "magnifyingglass")
            .picnicBackground()
            .navigationTitle("Search")
    }
}

#Preview {
    NavigationStack { SearchView() }
        .preferredColorScheme(.dark)
}
