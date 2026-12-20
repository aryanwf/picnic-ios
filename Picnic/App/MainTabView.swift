import SwiftUI

/// The three root tabs: Today, Explore and Me.
struct MainTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        TabView(selection: $state.selectedTab) {
            TodayView()
                .tabItem { Label(AppTab.today.title, systemImage: AppTab.today.systemImage) }
                .tag(AppTab.today)

            ExploreView()
                .tabItem { Label(AppTab.explore.title, systemImage: AppTab.explore.systemImage) }
                .tag(AppTab.explore)

            MeView()
                .tabItem { Label(AppTab.me.title, systemImage: AppTab.me.systemImage) }
                .tag(AppTab.me)
        }
        .achievementToasts()
    }
}
