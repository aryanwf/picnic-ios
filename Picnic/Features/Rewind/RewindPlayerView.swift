import SwiftUI

/// Rewind reels (spec N10): auto slideshow of keepers, export / share.
/// Stub: replace the placeholder with the real feature.
struct RewindPlayerView: View {
    var body: some View {
        FeaturePlaceholder(title: "Rewind", systemImage: "play.rectangle.on.rectangle")
            .picnicBackground()
            .navigationTitle("Rewind")
    }
}

#Preview {
    NavigationStack { RewindPlayerView() }
        .preferredColorScheme(.dark)
}
