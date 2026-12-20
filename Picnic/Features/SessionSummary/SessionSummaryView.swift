import SwiftUI

/// End-of-deck summary (spec §6.4): kept / archived / favorited counts, GB marked, streak flame, Empty archive CTA, Keepsake and Rewind entry points.
/// Stub: replace the placeholder with the real feature.
struct SessionSummaryView: View {
    var body: some View {
        FeaturePlaceholder(title: "Session Summary", systemImage: "party.popper")
            .picnicBackground()
            .navigationTitle("Session Summary")
    }
}

#Preview {
    NavigationStack { SessionSummaryView() }
        .preferredColorScheme(.dark)
}
