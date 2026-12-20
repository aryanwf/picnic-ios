import Foundation
import UserNotifications

/// UserDefaults keys for the daily goal and reminder (read them with `@AppStorage`).
extension AppSettings.Key {
    static let dailyGoalCount = "ritual.dailyGoal"
    static let dailyReminderOn = "ritual.reminderEnabled"
    static let dailyReminderHour = "ritual.reminderHour"
    static let dailyReminderMinute = "ritual.reminderMinute"
    /// `timeIntervalSinceReferenceDate` of the last "Reset stats" (0 = never).
    static let statsResetAt = "stats.resetAt"
}

/// Daily goal presets shown in onboarding and Settings.
enum DailyGoal {
    static let defaultValue = 25
    static let options: [Int] = [10, 25, 50, 100]

    static func label(for goal: Int) -> String {
        switch goal {
        case ..<15: return "Nibble"
        case ..<40: return "Snack"
        case ..<75: return "Lunch"
        default: return "Feast"
        }
    }

    /// Rough time needed (about 6 seconds per photo).
    static func minutes(for goal: Int) -> Int {
        max(1, Int((Double(goal) * 6.0 / 60.0).rounded()))
    }
}

/// The repeating local "time for a picnic" notification.
enum DailyReminder {
    static let identifier = "picnic.dailyReminder"
    static let defaultHour = 19
    static let defaultMinute = 30

    private static let messages: [(String, String)] = [
        ("Your picnic basket is ready", "Twenty photos, three minutes. Let's go."),
        ("Remember this?", "A few forgotten moments are waiting for you."),
        ("Keep the streak going", "A quick sort keeps your library tidy and your streak alive.")
    ]

    /// Asks for notification permission. Returns true if alerts are allowed.
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    static func isAuthorized() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    static func isDenied() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .denied
    }

    /// Requests permission if needed and schedules the daily reminder. Returns false if notifications are not allowed.
    @discardableResult
    static func schedule(hour: Int, minute: Int) async -> Bool {
        guard await requestAuthorization() else { return false }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        let message = messages[Calendar.current.component(.weekday, from: Date()) % messages.count]
        let content = UNMutableNotificationContent()
        content.title = message.0
        content.body = message.1
        content.sound = .default

        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// A `Date` today at the given time, for `DatePicker` bindings.
    static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }
}
