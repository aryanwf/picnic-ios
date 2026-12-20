import SwiftData
import SwiftUI
import UIKit

/// First-run flow (spec 6.1): welcome, privacy promise, photo access (with limited-library handling),
/// "your life in photos" reveal, and the daily ritual (goal, reminder, smart analysis).
struct OnboardingView: View {
    var onFinish: () -> Void

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    @AppStorage(AppSettings.Key.dailyGoalCount) private var dailyGoal = DailyGoal.defaultValue
    @AppStorage(AppSettings.Key.dailyReminderOn) private var reminderOn = false
    @AppStorage(AppSettings.Key.dailyReminderHour) private var reminderHour = DailyReminder.defaultHour
    @AppStorage(AppSettings.Key.dailyReminderMinute) private var reminderMinute = DailyReminder.defaultMinute
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true

    @State private var step: Step = .welcome
    @State private var wantsReminder = true
    @State private var reminderTime = DailyReminder.date(hour: DailyReminder.defaultHour, minute: DailyReminder.defaultMinute)
    @State private var isFinishing = false
    @State private var isRequestingAccess = false

    enum Step: Int, CaseIterable {
        case welcome, privacy, photoAccess, years, ritual
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            progressDots
                .padding(.top, Spacing.sm)
            Spacer(minLength: 0)
            content
                .id(step)
                .picnicTransition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                              removal: .move(edge: .leading).combined(with: .opacity)))
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.bottom, Spacing.lg)
        .picnicBackground()
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.rawValue) { item in
                Capsule(style: .continuous)
                    .fill(item.rawValue <= step.rawValue ? PicnicColor.lime : PicnicColor.stroke)
                    .frame(width: item == step ? 22 : 8, height: 8)
            }
        }
        .picnicAnimation(Motion.snappy, value: step)
        .accessibilityHidden(true)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            VStack(spacing: Spacing.md) {
                Wordmark(size: 32, color: PicnicColor.lime)
                Text("Your memories deserve a picnic.")
                    .picnicDisplay(54)
                    .multilineTextAlignment(.center)
                Text("Swipe right to keep, left to archive. A few minutes a day and your library feels lighter.")
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        case .privacy:
            VStack(spacing: Spacing.md) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(PicnicColor.lime)
                    .symbolEffect(.bounce, value: step)
                Text("Nothing leaves your iPhone.")
                    .picnicDisplay(46)
                    .multilineTextAlignment(.center)
                Text("No cloud, no tracking, no ads, no swipe limits. Picnic sorts everything on device.")
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        case .photoAccess:
            VStack(spacing: Spacing.md) {
                Image(systemName: accessSymbol)
                    .font(.system(size: 52))
                    .foregroundStyle(PicnicColor.lime)
                    .contentTransition(.symbolEffect(.replace))
                Text(accessTitle)
                    .picnicDisplay(44)
                    .multilineTextAlignment(.center)
                Text(accessMessage)
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        case .years:
            OnboardingYearsReveal()
        case .ritual:
            ritual
        }
    }

    private var ritual: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Daily ritual")
                    .picnicLabel()
                Text("How big is your picnic?")
                    .picnicDisplay(42)
            }

            HStack(spacing: Spacing.xs) {
                ForEach(DailyGoal.options, id: \.self) { goal in
                    Button {
                        Haptics.selection()
                        dailyGoal = goal
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(goal)")
                                .font(PicnicFont.display(30))
                            Text(DailyGoal.label(for: goal))
                                .font(PicnicFont.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.sm)
                        .foregroundStyle(dailyGoal == goal ? PicnicColor.onLime : PicnicColor.textPrimary)
                        .background {
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .fill(dailyGoal == goal ? PicnicColor.lime : PicnicColor.surfaceGlass)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(PicnicColor.stroke, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(dailyGoal == goal ? .isSelected : [])
                }
            }
            Text("About \(DailyGoal.minutes(for: dailyGoal)) min a day.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)

            VStack(spacing: Spacing.sm) {
                Toggle(isOn: $wantsReminder) {
                    Label("Remind me daily", systemImage: "bell.badge")
                        .font(PicnicFont.headline)
                }
                if wantsReminder {
                    DatePicker("Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .font(PicnicFont.body)
                }
                Divider().overlay(PicnicColor.stroke)
                Toggle(isOn: $smartAnalysisEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Smart analysis", systemImage: "sparkles")
                            .font(PicnicFont.headline)
                        Text("Finds blurry shots and duplicates on device while Picnic is open.")
                            .font(PicnicFont.caption)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
            }
            .tint(PicnicColor.lime)
            .glassCard()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessSymbol: String {
        switch photos.authorization {
        case .authorized: return "checkmark.circle.fill"
        case .limited: return "photo.badge.plus"
        case .denied, .restricted: return "exclamationmark.lock"
        case .notDetermined: return "photo.stack"
        }
    }

    private var accessTitle: String {
        switch photos.authorization {
        case .authorized: return "All set."
        case .limited: return "Just a few photos?"
        case .denied, .restricted: return "Photo access is off."
        case .notDetermined: return "Let's open your library."
        }
    }

    private var accessMessage: String {
        switch photos.authorization {
        case .authorized: return "Your photos stay on this iPhone."
        case .limited: return "Picnic can only sort the photos you picked. Choose more now, or give full access in Settings for the whole picnic."
        case .denied, .restricted: return "Turn it on in the Settings app to start sorting. You can look around first."
        case .notDetermined: return "Picnic needs full access to help you sort and clean up. Everything happens on device."
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        switch step {
        case .welcome:
            Button("Let's go") { advance(to: .privacy) }
                .buttonStyle(.picnicPrimary)
        case .privacy:
            Button("Sounds good") { advance(to: .photoAccess) }
                .buttonStyle(.picnicPrimary)
        case .photoAccess:
            photoAccessActions
        case .years:
            Button("Plan my picnic") { advance(to: .ritual) }
                .buttonStyle(.picnicPrimary)
        case .ritual:
            Button {
                Task { await finish() }
            } label: {
                if isFinishing {
                    ProgressView().tint(PicnicColor.onLime)
                } else {
                    Text("Start sorting")
                }
            }
            .buttonStyle(.picnicPrimary)
            .disabled(isFinishing)
        }
    }

    @ViewBuilder
    private var photoAccessActions: some View {
        switch photos.authorization {
        case .authorized:
            Button("See my years") { advance(to: .years) }
                .buttonStyle(.picnicPrimary)
        case .limited:
            VStack(spacing: Spacing.sm) {
                Button("Continue with my selection") { advance(to: .years) }
                    .buttonStyle(.picnicPrimary)
                AdaptiveButtonRow(alignment: .center) {
                    Button("Pick more") { photos.presentLimitedLibraryPicker() }
                        .buttonStyle(.picnicSecondary)
                    Button("Full access") { openSettings() }
                        .buttonStyle(.picnicSecondary)
                }
            }
        case .denied, .restricted:
            VStack(spacing: Spacing.sm) {
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.picnicPrimary)
                Button("Not now") { advance(to: .ritual) }
                    .buttonStyle(.picnicSecondary)
            }
        case .notDetermined:
            VStack(spacing: Spacing.sm) {
                Button("Allow photo access") {
                    Task { await requestAccess() }
                }
                .buttonStyle(.picnicPrimary)
                .disabled(isRequestingAccess)
                Button("Not now") { advance(to: .ritual) }
                    .buttonStyle(.picnicSecondary)
            }
        }
    }

    private func requestAccess() async {
        isRequestingAccess = true
        let result = await photos.requestAuthorization()
        isRequestingAccess = false
        if result == .authorized {
            Haptics.success()
            advance(to: .years)
        } else if result == .limited {
            Haptics.selection()
        } else {
            Haptics.warning()
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    private func advance(to next: Step) {
        Haptics.selection()
        withPicnicAnimation(Motion.card) {
            step = next
        }
    }

    private func finish() async {
        isFinishing = true
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        reminderHour = components.hour ?? DailyReminder.defaultHour
        reminderMinute = components.minute ?? DailyReminder.defaultMinute
        let prefs = modelContext.userPrefs()
        if wantsReminder {
            let scheduled = await DailyReminder.schedule(hour: reminderHour, minute: reminderMinute)
            reminderOn = scheduled
            prefs.reminderTime = scheduled ? DateComponents(hour: reminderHour, minute: reminderMinute) : nil
        } else {
            reminderOn = false
            DailyReminder.cancel()
            prefs.reminderTime = nil
        }
        try? modelContext.save()
        isFinishing = false
        Haptics.success()
        onFinish()
    }
}

#Preview {
    OnboardingView {}
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
