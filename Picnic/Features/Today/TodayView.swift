import SwiftData
import SwiftUI

/// Today / Home tab (spec §6.2). Stub with quick deck entry points.
/// TODO(today): greeting, Big Number header, Picnic Basket card, On This Day carousel, Smart Stacks grid, Months list.
struct TodayView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    BigNumberHeader(value: "0 GB", label: "Freed")

                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            Text("Picnic Basket")
                                .font(PicnicFont.displayMedium)
                                .foregroundStyle(PicnicColor.textPrimary)
                            Text("15 photos · 3 min")
                                .font(PicnicFont.subheadline)
                                .foregroundStyle(PicnicColor.textSecondary)
                            Button("Start") { appState.openDeck(.onThisDay(Date())) }
                                .buttonStyle(.picnicPrimary(fullWidth: false))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SectionHeader("Decks")
                    HStack(spacing: Spacing.sm) {
                        Button("On This Day") { appState.openDeck(.onThisDay(Date())) }
                        Button("Shuffle") { appState.openDeck(.randomShuffle()) }
                        Button("Screenshots") { appState.openDeck(.screenshots) }
                    }
                    .buttonStyle(.picnicChip)
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .picnicBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Wordmark(size: 24)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.showArchive()
                    } label: {
                        Image(systemName: "archivebox")
                    }
                    .accessibilityLabel("Archive")
                }
            }
        }
    }
}

#Preview {
    TodayView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
