import SwiftUI

/// Daily 15-photo basket (spec N5): builds DayBasket and opens it as a deck.
/// Stub: replace the placeholder with the real feature.
struct BasketView: View {
    var body: some View {
        FeaturePlaceholder(title: "Picnic Basket", systemImage: "basket")
            .picnicBackground()
            .navigationTitle("Picnic Basket")
    }
}

#Preview {
    NavigationStack { BasketView() }
        .preferredColorScheme(.dark)
}
