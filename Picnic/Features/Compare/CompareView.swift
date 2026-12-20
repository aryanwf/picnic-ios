import SwiftUI

/// Compare similar shots (spec N2): 2-up/4-up grid, Best Shot crown, synced zoom, keep best + archive rest.
/// Stub: replace the placeholder with the real feature.
struct CompareView: View {
    var body: some View {
        FeaturePlaceholder(title: "Compare", systemImage: "square.grid.2x2")
            .picnicBackground()
            .navigationTitle("Compare")
    }
}

#Preview {
    NavigationStack { CompareView() }
        .preferredColorScheme(.dark)
}
