import Photos
import SwiftData
import SwiftUI

/// Full-screen swipe deck (spec §6.3). Presented by `RootView` when `appState.activeDeck` is set.
/// Stub: loads the deck and shows its size.
/// TODO(swiper): card stack, action dock, gestures, album tray, undo, and the session summary at the end.
struct SwiperView: View {
    let deck: DeckSource

    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @State private var assets: [PHAsset] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                Text(deck.title)
                    .picnicDisplay(44)
                if isLoading {
                    ProgressView()
                } else {
                    Text("\(assets.count) items")
                        .font(PicnicFont.number(20))
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .picnicBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        appState.closeDeck()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .task(id: deck) {
            isLoading = true
            assets = await photos.loadAssets(for: deck)
            isLoading = false
        }
    }
}

#Preview {
    SwiperView(deck: .screenshots)
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
