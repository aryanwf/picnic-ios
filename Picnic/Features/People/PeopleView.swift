import SwiftUI

/// People sorting (spec N7): on-device face clusters, naming, person decks.
/// Stub: replace the placeholder with the real feature.
struct PeopleView: View {
    var body: some View {
        FeaturePlaceholder(title: "People", systemImage: "person.2")
            .picnicBackground()
            .navigationTitle("People")
    }
}

#Preview {
    NavigationStack { PeopleView() }
        .preferredColorScheme(.dark)
}
