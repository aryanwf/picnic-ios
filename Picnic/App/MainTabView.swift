import SwiftData
import SwiftUI

/// The four root tabs: Today, Explore, Shrink and Me.
struct MainTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.Key.showShrinkBadge) private var showShrinkBadge = true

    private var shrinkLibrary: ShrinkLibraryModel { ShrinkLibraryModel.shared }

    /// Re-measures the videos (from the cache, so it's cheap) after library and access changes.
    private var shrinkRefreshKey: String {
        "\(photos.changeToken)|\(photos.authorization.canRead)|\(photos.authorization == .limited)"
    }

    /// The number of videos that would each free over 50 MB, capped at "9+" to stay calm. Hidden when there are
    /// none, while measuring, during a run, or when turned off in Settings.
    private var shrinkBadge: Text? {
        guard showShrinkBadge, photos.authorization.canRead, shrinkLibrary.hasLoaded, !ShrinkQueue.shared.isRunning else { return nil }
        let count = shrinkLibrary.bigWinCount
        guard count > 0 else { return nil }
        return Text(count > 9 ? "9+" : "\(count)")
    }

    var body: some View {
        @Bindable var state = appState

        TabView(selection: $state.selectedTab) {
            TodayView()
                .tabItem { Label(AppTab.today.title, systemImage: AppTab.today.systemImage) }
                .tag(AppTab.today)

            ExploreView()
                .tabItem { Label(AppTab.explore.title, systemImage: AppTab.explore.systemImage) }
                .tag(AppTab.explore)

            ShrinkTabView()
                .tabItem { Label(AppTab.shrink.title, systemImage: AppTab.shrink.systemImage) }
                .badge(shrinkBadge)
                .tag(AppTab.shrink)

            MeView()
                .tabItem { Label(AppTab.me.title, systemImage: AppTab.me.systemImage) }
                .tag(AppTab.me)
        }
        .achievementToasts()
        .task(id: shrinkRefreshKey) {
            if shrinkLibrary.hasLoaded {
                // Library changes often come in bursts (a save, then iCloud updates), so let them settle.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { return }
            }
            await shrinkLibrary.refresh(photos: photos, context: modelContext)
        }
    }
}
