import Foundation
import Photos
import SwiftData

/// Bridges App Intents to the running app. `RootView` attaches the live `AppState`, model container and
/// photo library on launch. Actions that arrive before that are queued and run once attached.
@MainActor
final class IntentRouter {
    static let shared = IntentRouter()

    enum Action {
        case basket
        case shuffle
    }

    private weak var appState: AppState?
    private weak var photoLibrary: PhotoLibraryService?
    private(set) var modelContainer: ModelContainer?
    private var pending: Action?

    private init() {}

    func attach(appState: AppState, container: ModelContainer, photos: PhotoLibraryService) {
        self.appState = appState
        self.modelContainer = container
        self.photoLibrary = photos
        if let action = pending {
            pending = nil
            perform(action)
        }
    }

    func perform(_ action: Action) {
        guard let appState else {
            pending = action
            return
        }
        switch action {
        case .shuffle:
            appState.openDeck(.randomShuffle())
        case .basket:
            Task { await openBasket(appState) }
        }
    }

    // MARK: Basket

    /// Opens today's basket (building it with `BasketService` if needed), or On This Day as a fallback.
    private func openBasket(_ appState: AppState) async {
        guard let container = modelContainer, let photos = photoLibrary else {
            appState.openDeck(.onThisDay(Date()))
            return
        }
        let context = container.mainContext
        if let basket = await BasketService.ensureTodaysBasket(context: context, photos: photos) {
            appState.selectedTab = .today
            appState.openDeck(BasketService.deck(for: basket, decided: context.decidedAssetIDs()))
        } else {
            appState.openDeck(.onThisDay(Date()))
        }
    }

    // MARK: Stats

    struct Stats {
        var bytesFreed: Int64
        var cleanups: Int
        var archivedBytes: Int64
        var archivedCount: Int
        var streak: Int
    }

    func stats() -> Stats {
        let container = modelContainer ?? PicnicStore.makeContainer()
        let context = modelContainer != nil ? container.mainContext : ModelContext(container)
        let events = (try? context.fetch(FetchDescriptor<CleanupEvent>())) ?? []
        let archived = context.assetRecords(withDecision: .archived)
        var prefsDescriptor = FetchDescriptor<UserPrefs>()
        prefsDescriptor.fetchLimit = 1
        let streak = (try? context.fetch(prefsDescriptor))?.first?.streakCount ?? 0
        return Stats(
            bytesFreed: events.reduce(Int64(0)) { $0 + $1.bytesFreed },
            cleanups: events.count,
            archivedBytes: archived.reduce(Int64(0)) { $0 + $1.byteSize },
            archivedCount: archived.count,
            streak: streak
        )
    }
}
