import Foundation
import Observation

/// Root tabs.
enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case today, explore, shrink, me

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .explore: return "Explore"
        case .shrink: return "Shrink"
        case .me: return "Me"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "sun.horizon"
        case .explore: return "safari"
        case .shrink: return AppTab.shrinkSymbol
        case .me: return "person.crop.circle"
        }
    }

    /// The Shrink symbol, also used by its buttons, the Me row, the Today teaser and the shortcut.
    static let shrinkSymbol = "arrow.down.right.and.arrow.up.left"
}

/// App-wide navigation state. Inject it with `.environment(appState)` and read it with
/// `@Environment(AppState.self) private var appState`.
///
/// - Open the swiper from anywhere with `appState.openDeck(.month(ym))`. `RootView` presents it full screen.
/// - Show the Archive sheet with `appState.showArchive()`.
@Observable
final class AppState {
    var selectedTab: AppTab = .today
    /// The deck shown in the full-screen swiper (nil = none).
    var activeDeck: DeckSource?
    var isArchivePresented = false
    var isSettingsPresented = false
    /// The storage breakdown, pushed in the Me tab.
    var isStorageShown = false
    /// The "Keep only edits" explanation screen, pushed in the Explore tab.
    var isEditedPhotosShown = false

    func openDeck(_ source: DeckSource) {
        activeDeck = source
    }

    func closeDeck() {
        activeDeck = nil
    }

    func showArchive() {
        activeDeck = nil
        isArchivePresented = true
    }

    func showSettings() {
        activeDeck = nil
        isArchivePresented = false
        isSettingsPresented = true
    }

    /// Opens a deck from outside the current screen (deep links, intents). Whatever modal is up is dismissed
    /// first, because SwiftUI can't present the swiper over the Archive or Settings sheet.
    func present(_ deck: DeckSource) {
        dismissModals { $0.activeDeck = deck }
    }

    /// Switches to a tab from outside it (deep links, intents, teaser cards), dismissing whatever modal is up.
    func show(_ tab: AppTab) {
        dismissModals { $0.selectedTab = tab }
    }

    /// Opens the storage breakdown in the Me tab from anywhere (deep link, the Shrink tab).
    func showStorage() {
        dismissModals {
            $0.selectedTab = .me
            $0.isStorageShown = true
        }
    }

    /// Opens Explore › Tools › Edited photos (the explanation screen, never the review) from the storage breakdown.
    func showEditedPhotos() {
        dismissModals {
            $0.selectedTab = .explore
            $0.isEditedPhotosShown = true
        }
    }

    /// Dismisses the swiper and sheets, then runs `then` once they're gone.
    private func dismissModals(then: @escaping (AppState) -> Void) {
        let hadModal = activeDeck != nil || isArchivePresented || isSettingsPresented
        activeDeck = nil
        isArchivePresented = false
        isSettingsPresented = false
        guard hadModal else {
            then(self)
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self else { return }
            then(self)
        }
    }

    /// Deep links:
    /// `picnic://deck/onThisDay`, `picnic://deck/shuffle`, `picnic://deck/screenshots`,
    /// `picnic://deck/month/2021-07`, `picnic://deck/album/<localIdentifier>`,
    /// `picnic://archive`, `picnic://tab/<today|explore|shrink|me>`, `picnic://settings`, `picnic://storage`.
    func handle(url: URL) {
        guard url.scheme == "picnic", let host = url.host else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "deck":
            guard let kind = parts.first else { return }
            let rest = parts.dropFirst().joined(separator: "/")
            switch kind {
            case "onThisDay": present(.onThisDay(Date()))
            case "shuffle": present(.randomShuffle())
            case "screenshots": present(.screenshots)
            case "month":
                if let ym = YearMonth(key: rest) { present(.month(ym)) }
            case "album":
                if !rest.isEmpty { present(.album(id: rest, title: "Album")) }
            default: break
            }
        case "archive":
            dismissModals { $0.isArchivePresented = true }
        case "settings":
            dismissModals { $0.isSettingsPresented = true }
        case "storage":
            showStorage()
        case "tab":
            if let name = parts.first, let tab = AppTab(rawValue: name) {
                show(tab)
            }
        default:
            break
        }
    }
}
