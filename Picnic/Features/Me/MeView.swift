import SwiftUI

/// Me tab (spec §6.7): Garden, Achievements, Stats, Settings.
/// TODO(me): real header with streak / freed / sorted numbers.
struct MeView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.lg) {
                        BigNumberHeader(value: "0", label: "Day streak", size: 40)
                        BigNumberHeader(value: "0 GB", label: "Freed", size: 40)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    NavigationLink("Garden") { GardenView() }
                    NavigationLink("Stats") { StatsView() }
                    NavigationLink("Settings") { SettingsView() }
                }
                .listRowBackground(PicnicColor.surfaceGlass)
            }
            .scrollContentBackground(.hidden)
            .picnicBackground()
            .navigationTitle("Me")
        }
    }
}

#Preview {
    MeView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .preferredColorScheme(.dark)
}
