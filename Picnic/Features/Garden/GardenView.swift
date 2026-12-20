import SwiftUI

/// Garden of Memories (spec N9): procedural picnic scene and achievements.
/// Stub: replace the placeholder with the real feature.
struct GardenView: View {
    var body: some View {
        FeaturePlaceholder(title: "Garden", systemImage: "leaf")
            .picnicBackground()
            .navigationTitle("Garden")
    }
}

#Preview {
    NavigationStack { GardenView() }
        .preferredColorScheme(.dark)
}
