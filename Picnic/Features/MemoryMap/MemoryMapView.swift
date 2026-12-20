import SwiftUI

/// Memory Map (spec N4): photo clusters on a map, Trips list, trip detail opens a deck.
/// Stub: replace the placeholder with the real feature.
struct MemoryMapView: View {
    var body: some View {
        FeaturePlaceholder(title: "Memory Map", systemImage: "map")
            .picnicBackground()
            .navigationTitle("Memory Map")
    }
}

#Preview {
    NavigationStack { MemoryMapView() }
        .preferredColorScheme(.dark)
}
