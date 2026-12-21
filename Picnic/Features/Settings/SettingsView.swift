import SwiftData
import SwiftUI
import UIKit

/// Settings (spec 6.7). Pushed from Me, or shown as a sheet through `appState.showSettings()`.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    @AppStorage(AppSettings.Key.appearance) private var appearanceRaw = AppearanceMode.dark.rawValue
    @AppStorage(AppSettings.Key.hapticsEnabled) private var hapticsEnabled = true
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @AppStorage(AppSettings.Key.finishConfetti) private var finishConfetti = true
    @AppStorage(AppSettings.Key.videoAutoplay) private var videoAutoplayRaw = VideoAutoplayMode.on.rawValue
    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true
    @AppStorage(AppSettings.Key.showShrinkBadge) private var showShrinkBadge = true
    @AppStorage(AppSettings.Key.dailyGoalCount) private var dailyGoal = DailyGoal.defaultValue
    @AppStorage(AppSettings.Key.dailyReminderOn) private var reminderOn = false
    @AppStorage(AppSettings.Key.dailyReminderHour) private var reminderHour = DailyReminder.defaultHour
    @AppStorage(AppSettings.Key.dailyReminderMinute) private var reminderMinute = DailyReminder.defaultMinute

    @State private var notificationsDenied = false
    @State private var confirmResetStats = false
    @State private var confirmForgetDecisions = false
    @State private var resetMessage: String?

    private var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var reminderDate: Binding<Date> {
        Binding(
            get: { DailyReminder.date(hour: reminderHour, minute: reminderMinute) },
            set: { newValue in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                reminderHour = components.hour ?? DailyReminder.defaultHour
                reminderMinute = components.minute ?? DailyReminder.defaultMinute
                Task { await applyReminder() }
            }
        )
    }

    private var reminderToggle: Binding<Bool> {
        Binding(
            get: { reminderOn },
            set: { newValue in
                reminderOn = newValue
                Task { await applyReminder() }
            }
        )
    }

    var body: some View {
        Form {
            UpdateSettingsSection()

            Section("Appearance") {
                Picker("Theme", selection: $appearanceRaw) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Haptics", isOn: $hapticsEnabled)
                Toggle("Gentle Mode", isOn: $gentleMode)
                Toggle("Confetti for finished decks", isOn: $finishConfetti)
            } header: {
                Text("Feel")
            } footer: {
                Text("Gentle Mode calms motion and colors, and also hides confetti.")
            }

            Section {
                Picker("Autoplay videos", selection: $videoAutoplayRaw) {
                    ForEach(VideoAutoplayMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                Toggle("Show file sizes", isOn: $showFileSizes)
            } header: {
                Text("Swiping")
            } footer: {
                Text("Videos play on their own when they reach the top of the deck, muted until you turn the sound on, and Live Photos play their motion once. \"On Wi-Fi only\" skips iCloud downloads on cellular and in Low Data Mode. File sizes show how much space each photo or video takes, including a Live Photo's video and an edit's original.")
            }

            Section {
                Toggle("Show Shrink badge", isOn: $showShrinkBadge)
            } header: {
                Text("Shrink")
            } footer: {
                Text("A small number on the Shrink tab counts the videos that would each free more than \(ByteFormatter.string(ShrinkVideoItem.bigWinBytes)).")
            }

            Section {
                Picker("Daily goal", selection: $dailyGoal) {
                    ForEach(DailyGoal.options, id: \.self) { goal in
                        Text("\(goal) photos \u{00B7} \(DailyGoal.label(for: goal))").tag(goal)
                    }
                }
                Toggle("Daily reminder", isOn: reminderToggle)
                if reminderOn {
                    DatePicker("Remind me at", selection: reminderDate, displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("Daily ritual")
            } footer: {
                if notificationsDenied {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notifications are turned off for Picnic.")
                        Button("Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        }
                        .font(PicnicFont.footnote.weight(.semibold))
                    }
                } else {
                    Text("About \(DailyGoal.minutes(for: dailyGoal)) min a day. One gentle nudge, never more.")
                }
            }

            AnalysisSettingsSection()

            Section {
                Button("Reset stats", role: .destructive) {
                    confirmResetStats = true
                }
                Button("Forget sorting decisions", role: .destructive) {
                    confirmForgetDecisions = true
                }
            } header: {
                Text("Progress")
            } footer: {
                Text(resetMessage ?? "Your photos and the Archive are never touched by a reset.")
            }

            Section("About") {
                LabeledContent("Version", value: versionString)
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Made for good vibes and joyful nostalgia.")
                        .font(PicnicFont.subheadline)
                    Text("Your photos never leave your device. No ads, no tracking, no swipe limits.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                    Text("Inspired by Picnic (picnic.photos). An independent project, not affiliated with its makers.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
                .padding(.vertical, 2)
            }
        }
        .tint(PicnicColor.lime)
        .scrollContentBackground(.hidden)
        .picnicBackground(animated: false)
        .navigationTitle("Settings")
        .confirmationDialog("Reset stats?", isPresented: $confirmResetStats, titleVisibility: .visible) {
            Button("Reset stats", role: .destructive) { resetStats() }
        } message: {
            Text("Clears sessions, space-freed history, baskets and achievements. Sorting progress and the Archive stay.")
        }
        .confirmationDialog("Forget sorting decisions?", isPresented: $confirmForgetDecisions, titleVisibility: .visible) {
            Button("Forget decisions", role: .destructive) { forgetDecisions() }
        } message: {
            Text("Kept and \"later\" photos will show up in decks again. Archived photos stay in the Archive.")
        }
        .task {
            if reminderOn {
                notificationsDenied = await DailyReminder.isDenied()
            }
        }
    }

    // MARK: Actions

    private func applyReminder() async {
        let prefs = modelContext.userPrefs()
        if reminderOn {
            let scheduled = await DailyReminder.schedule(hour: reminderHour, minute: reminderMinute)
            if scheduled {
                notificationsDenied = false
                prefs.reminderTime = DateComponents(hour: reminderHour, minute: reminderMinute)
            } else {
                reminderOn = false
                notificationsDenied = await DailyReminder.isDenied()
                prefs.reminderTime = nil
            }
        } else {
            DailyReminder.cancel()
            prefs.reminderTime = nil
        }
        try? modelContext.save()
    }

    private func resetStats() {
        try? modelContext.delete(model: SortSession.self)
        try? modelContext.delete(model: CleanupEvent.self)
        try? modelContext.delete(model: Achievement.self)
        try? modelContext.delete(model: DayBasket.self)
        UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: AppSettings.Key.statsResetAt)
        try? modelContext.save()
        Haptics.success()
        resetMessage = "Stats reset. A fresh picnic starts now."
    }

    private func forgetDecisions() {
        let kept = modelContext.assetRecords(withDecision: .kept)
        let later = modelContext.assetRecords(withDecision: .later)
        for record in kept + later {
            record.decision = .undecided
        }
        try? modelContext.save()
        Haptics.success()
        resetMessage = "Forgot \(kept.count + later.count) decisions."
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
