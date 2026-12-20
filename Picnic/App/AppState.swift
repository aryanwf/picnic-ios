import Foundation
import Observation

/// Root tabs.
enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case today, explore, me

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .explore: return "Explore"
        case .me: return "Me"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "sun.horizon"
        case .explore: return "safari"
        case .me: return "person.crop.circle"
        }
    }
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
        isSettingsPresented = true
    }

    /// Deep links:
    /// `picnic://deck/onThisDay`, `picnic://deck/shuffle`, `picnic://deck/screenshots`,
    /// `picnic://deck/month/2021-07`, `picnic://deck/album/<localIdentifier>`,
    /// `picnic://archive`, `picnic://tab/<today|explore|me>`, `picnic://settings`.
    func handle(url: URL) {
        guard url.scheme == "picnic", let host = url.host else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "deck":
            guard let kind = parts.first else { return }
            let rest = parts.dropFirst().joined(separator: "/")
            switch kind {
            case "onThisDay": openDeck(.onThisDay(Date()))
            case "shuffle": openDeck(.randomShuffle())
            case "screenshots": openDeck(.screenshots)
            case "month":
                if let ym = YearMonth(key: rest) { openDeck(.month(ym)) }
            case "album":
                if !rest.isEmpty { openDeck(.album(id: rest, title: "Album")) }
            default: break
            }
        case "archive":
            showArchive()
        case "settings":
            showSettings()
        case "tab":
            if let name = parts.first, let tab = AppTab(rawValue: name) {
                activeDeck = nil
                selectedTab = tab
            }
        default:
            break
        }
    }
}
