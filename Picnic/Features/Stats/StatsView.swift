import SwiftUI

/// Stats: GB freed over time, sorted % by year, streak heatmap (Swift Charts).
/// Stub: replace the placeholder with the real feature.
struct StatsView: View {
    var body: some View {
        FeaturePlaceholder(title: "Stats", systemImage: "chart.bar.xaxis")
            .picnicBackground()
            .navigationTitle("Stats")
    }
}

#Preview {
    NavigationStack { StatsView() }
        .preferredColorScheme(.dark)
}
