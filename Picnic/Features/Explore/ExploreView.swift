import SwiftUI

/// Explore tab (spec §6.5): semantic search, Memory Map, People, Albums.
/// TODO(explore): search bar + vibe chips, and the real section content.
struct ExploreView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink("Search") { SearchView() }
                    NavigationLink("Memory Map") { MemoryMapView() }
                    NavigationLink("People") { PeopleView() }
                    NavigationLink("Albums") { AlbumsView() }
                    NavigationLink("Smart Stacks") { SmartStacksView() }
                }
                .listRowBackground(PicnicColor.surfaceGlass)
            }
            .scrollContentBackground(.hidden)
            .picnicBackground()
            .navigationTitle("Explore")
        }
    }
}

#Preview {
    ExploreView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .preferredColorScheme(.dark)
}
