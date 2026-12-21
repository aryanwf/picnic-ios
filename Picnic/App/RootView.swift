import SwiftData
import SwiftUI

/// Switches between onboarding and the tab shell, and hosts the app-wide modals
/// (swiper, archive, settings) driven by `AppState`.
struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.Key.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @AppStorage(AppSettings.Key.appearance) private var appearanceRaw = AppearanceMode.dark.rawValue

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .dark
    }

    var body: some View {
        @Bindable var state = appState

        ZStack {
            if hasCompletedOnboarding {
                MainTabView()
                    .transition(.opacity)
            } else {
                OnboardingView {
                    withPicnicAnimation(Motion.smooth) {
                        hasCompletedOnboarding = true
                    }
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) { UpdateOverlay() }
        .fullScreenCover(item: $state.activeDeck) { deck in
            SwiperView(deck: deck)
                .environment(appState)
                .environment(photos)
        }
        .sheet(isPresented: $state.isArchivePresented) {
            ArchiveView()
                .environment(appState)
                .environment(photos)
        }
        .sheet(isPresented: $state.isSettingsPresented) {
            NavigationStack {
                SettingsView()
            }
            .environment(appState)
            .environment(photos)
        }
        .tint(PicnicColor.lime)
        .preferredColorScheme(appearance.colorScheme)
        .onOpenURL { url in
            appState.handle(url: url)
        }
        .onAppear {
            IntentRouter.shared.attach(appState: appState, container: modelContext.container, photos: photos)
        }
        .task {
            await DailyReminder.refreshScheduledContent()
        }
        .task(id: photos.authorization) {
            await ShrunkCopyBackfill.runIfNeeded(photos: photos, context: modelContext)
            await ShrunkCopyRepair.runIfNeeded(photos: photos, context: modelContext)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                photos.refreshAuthorization()
            }
        }
        .smartAnalysisDriver()
    }
}

#Preview {
    RootView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
}
