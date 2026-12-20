import SwiftUI

/// Keepsake cards (spec N6): templates, filters, caption, ShareLink.
/// Stub: replace the placeholder with the real feature.
struct KeepsakeEditorView: View {
    var body: some View {
        FeaturePlaceholder(title: "Keepsake", systemImage: "photo.artframe")
            .picnicBackground()
            .navigationTitle("Keepsake")
    }
}

#Preview {
    NavigationStack { KeepsakeEditorView() }
        .preferredColorScheme(.dark)
}
