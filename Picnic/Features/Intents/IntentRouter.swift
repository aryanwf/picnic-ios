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
        case shrink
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
            appState.present(.randomShuffle())
        case .basket:
            Task { await openBasket(appState) }
        case .shrink:
            appState.show(.shrink)
        }
    }

    // MARK: Basket

    /// Opens today's basket (building it with `BasketService` if needed), or On This Day as a fallback.
    private func openBasket(_ appState: AppState) async {
        guard let container = modelContainer, let photos = photoLibrary else {
            appState.present(.onThisDay(Date()))
            return
        }
        let context = container.mainContext
        if let basket = await BasketService.ensureTodaysBasket(context: context, photos: photos) {
            appState.selectedTab = .today
            let available = await BasketService.loadAvailableIDs(in: basket, photos: photos)
            let undecided = Decision.undecided.rawValue
            let records = (try? context.fetch(FetchDescriptor<AssetRecord>(
                predicate: #Predicate<AssetRecord> { $0.decisionRaw != undecided }
            ))) ?? []
            let progress = BasketProgress(basket: basket, available: available, records: records)
            appState.present(BasketService.deck(for: basket, progress: progress))
        } else {
            appState.present(.onThisDay(Date()))
        }
    }

    // MARK: Stats

    struct Stats {
        var bytesFreed: Int64
        var cleanups: Int
        var archivedBytes: Int64
        var archivedCount: Int
        var shrinkSavedBytes: Int64
    }

    func stats() -> Stats {
        let context = (modelContainer ?? PicnicStore.shared).mainContext
        let events = (try? context.fetch(FetchDescriptor<CleanupEvent>())) ?? []
        let archived = context.assetRecords(withDecision: .archived)
        return Stats(
            bytesFreed: events.reduce(Int64(0)) { $0 + $1.bytesFreed },
            cleanups: events.count,
            archivedBytes: archived.reduce(Int64(0)) { $0 + $1.byteSize },
            archivedCount: archived.count,
            shrinkSavedBytes: context.totalShrinkSavedBytes()
        )
    }
}
