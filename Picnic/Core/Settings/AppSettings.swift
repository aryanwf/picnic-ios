import SwiftUI

/// Lightweight device preferences stored in `UserDefaults`. Read them with `@AppStorage(AppSettings.Key.x)`.
/// They live here, not in SwiftData, because non-view code (haptics, motion) reads them synchronously.
/// Progress-type state (reminders, home location) lives in the `UserPrefs` SwiftData model.
enum AppSettings {
    enum Key {
        static let hasCompletedOnboarding = "onboarding.completed"
        static let appearance = "settings.appearance"
        static let hapticsEnabled = "settings.hapticsEnabled"
        static let gentleMode = "settings.gentleMode"
        static let smartAnalysisEnabled = "settings.smartAnalysisEnabled"
        /// Inline swiper videos play without sound (default true), toggled from the card.
        static let videoMuted = "settings.videoMuted"
        /// `VideoAutoplayMode` raw value (default `.on`).
        static let videoAutoplay = "settings.videoAutoplay"
        /// Size pills on swipe cards, the full-screen viewer and thumbnails (default true).
        static let showFileSizes = "settings.showFileSizes"
        /// A light confetti shower on the summary after finishing a whole deck (default true).
        static let finishConfetti = "settings.finishConfetti"
        /// The count of big wins on the Shrink tab (default true).
        static let showShrinkBadge = "settings.showShrinkBadge"
    }
}

/// Whether swiper videos (and Live Photos) play by themselves on the top card.
/// Stored as its raw value under `AppSettings.Key.videoAutoplay`.
enum VideoAutoplayMode: String, CaseIterable, Identifiable {
    case on, wifiOnly, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .on: return "On"
        case .wifiOnly: return "On Wi-Fi only"
        case .off: return "Off"
        }
    }

    init(storedValue: String) {
        self = VideoAutoplayMode(rawValue: storedValue) ?? .on
    }
}

/// Appearance choice in Settings. Stored as its raw value under `AppSettings.Key.appearance`.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .system: return "Auto"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}
