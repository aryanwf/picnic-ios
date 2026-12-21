import AppIntents
import Foundation

/// "Start a Picnic": opens today's Picnic Basket in the swiper.
struct StartPicnicIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a Picnic"
    static var description = IntentDescription("Opens today's Picnic Basket, a few minutes of swiping.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.perform(.basket)
        return .result()
    }
}

/// "Shuffle my photos": opens a random deck of memories.
struct ShufflePhotosIntent: AppIntent {
    static var title: LocalizedStringResource = "Shuffle My Photos"
    static var description = IntentDescription("Opens Picnic with a random deck of your memories.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.perform(.shuffle)
        return .result()
    }
}

/// "Shrink my videos": opens the Shrink tab with the biggest wins.
struct ShrinkVideosIntent: AppIntent {
    static var title: LocalizedStringResource = "Shrink My Videos"
    static var description = IntentDescription("Opens Picnic's Shrink tab with your biggest videos and how much space shrinking them could free.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentRouter.shared.perform(.shrink)
        return .result()
    }
}

/// "How much space have I freed?": reads the cleanup stats and answers without opening the app.
struct SpaceFreedIntent: AppIntent {
    static var title: LocalizedStringResource = "How Much Space Have I Freed"
    static var description = IntentDescription("Tells you how much storage you've freed with Picnic.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = Self.message(for: IntentRouter.shared.stats())
        return .result(dialog: "\(message)")
    }

    static func message(for stats: IntentRouter.Stats) -> String {
        let freed = ByteFormatter.string(stats.bytesFreed)
        let waiting = ByteFormatter.string(stats.archivedBytes)
        var parts: [String] = []
        if stats.bytesFreed > 0 {
            let times = stats.cleanups == 1 ? "one cleanup" : "\(stats.cleanups) cleanups"
            parts.append("You've freed \(freed) with Picnic across \(times).")
        } else {
            parts.append("You haven't emptied your Archive yet.")
        }
        if stats.shrinkSavedBytes > 0 {
            parts.append("Shrinking videos has saved \(ByteFormatter.string(stats.shrinkSavedBytes)).")
        }
        if stats.archivedCount > 0 {
            let items = stats.archivedCount == 1 ? "1 item" : "\(stats.archivedCount) items"
            parts.append("\(items) (\(waiting)) are waiting in the Archive.")
        }
        return parts.joined(separator: " ")
    }
}

/// Siri and Shortcuts phrases. Every phrase has to mention the app name.
struct PicnicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartPicnicIntent(),
            phrases: [
                "Start a \(.applicationName)",
                "Start my \(.applicationName) basket",
                "Open my \(.applicationName) basket"
            ],
            shortTitle: "Start a Picnic",
            systemImageName: "basket.fill"
        )
        AppShortcut(
            intent: ShufflePhotosIntent(),
            phrases: [
                "Shuffle my photos in \(.applicationName)",
                "\(.applicationName) shuffle",
                "Show me random memories in \(.applicationName)"
            ],
            shortTitle: "Shuffle my photos",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: ShrinkVideosIntent(),
            phrases: [
                "Shrink my videos in \(.applicationName)",
                "Shrink my videos with \(.applicationName)",
                "\(.applicationName) shrink my videos"
            ],
            shortTitle: "Shrink my videos",
            systemImageName: "arrow.down.right.and.arrow.up.left"
        )
        AppShortcut(
            intent: SpaceFreedIntent(),
            phrases: [
                "How much space have I freed with \(.applicationName)",
                "How much space did \(.applicationName) free",
                "\(.applicationName) stats"
            ],
            shortTitle: "Space freed",
            systemImageName: "internaldrive"
        )
    }
}
