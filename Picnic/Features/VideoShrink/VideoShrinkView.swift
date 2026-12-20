import SwiftUI

/// Video trim & shrink (spec N8): HEVC re-encode or trim, save new and archive the original.
/// Stub: replace the placeholder with the real feature.
struct VideoShrinkView: View {
    var body: some View {
        FeaturePlaceholder(title: "Shrink Video", systemImage: "arrow.down.right.and.arrow.up.left")
            .picnicBackground()
            .navigationTitle("Shrink Video")
    }
}

#Preview {
    NavigationStack { VideoShrinkView() }
        .preferredColorScheme(.dark)
}
