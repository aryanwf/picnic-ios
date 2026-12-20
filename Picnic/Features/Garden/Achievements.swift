import Foundation
import SwiftData
import SwiftUI

/// A badge the user can earn (spec N9). Progress is stored in the `Achievement` model under `key`.
struct AchievementDefinition: Identifiable, Hashable {
    enum Metric: Hashable {
        case sorted, screenshotsArchived, gigabytesFreed, streak, yearsTouched, fullMonths, baskets, favorites, sessions
    }

    let key: String
    let title: String
    let detail: String
    let systemImage: String
    let metric: Metric
    let target: Double
    var tint: Color = PicnicColor.lime

    var id: String { key }

    func value(in stats: PicnicStats) -> Double {
        switch metric {
        case .sorted: return Double(stats.sortedCount)
        case .screenshotsArchived: return Double(stats.screenshotsArchived)
        case .gigabytesFreed: return Double(stats.bytesFreed) / 1_000_000_000
        case .streak: return Double(max(stats.currentStreak, stats.longestStreak))
        case .yearsTouched: return Double(stats.yearsTouched)
        case .fullMonths: return Double(stats.fullySortedMonths)
        case .baskets: return Double(stats.completedBaskets)
        case .favorites: return Double(stats.favoriteCount)
        case .sessions: return Double(stats.sessionCount)
        }
    }

    func progress(in stats: PicnicStats) -> Double {
        guard target > 0 else { return 0 }
        return min(1, max(0, value(in: stats) / target))
    }

    static func == (lhs: AchievementDefinition, rhs: AchievementDefinition) -> Bool { lhs.key == rhs.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

enum AchievementCatalog {
    static let all: [AchievementDefinition] = [
        AchievementDefinition(key: "first_bite", title: "First Bite", detail: "Sort your first photo.", systemImage: "hand.tap", metric: .sorted, target: 1),
        AchievementDefinition(key: "century", title: "Century", detail: "Sort 100 photos.", systemImage: "100.circle", metric: .sorted, target: 100),
        AchievementDefinition(key: "thousand_club", title: "Thousand Club", detail: "Sort 1,000 photos.", systemImage: "star.circle", metric: .sorted, target: 1_000, tint: PicnicColor.orchid),
        AchievementDefinition(key: "screenshot_slayer", title: "Screenshot Slayer", detail: "Archive 50 screenshots.", systemImage: "camera.viewfinder", metric: .screenshotsArchived, target: 50, tint: PicnicColor.archive),
        AchievementDefinition(key: "gigabyte_gardener", title: "Gigabyte Gardener", detail: "Free up 1 GB.", systemImage: "leaf", metric: .gigabytesFreed, target: 1, tint: PicnicColor.keep),
        AchievementDefinition(key: "ten_gb_club", title: "10 GB Club", detail: "Free up 10 GB.", systemImage: "externaldrive.badge.checkmark", metric: .gigabytesFreed, target: 10, tint: PicnicColor.keep),
        AchievementDefinition(key: "warm_basket", title: "Warm Basket", detail: "Sort 3 days in a row.", systemImage: "flame", metric: .streak, target: 3),
        AchievementDefinition(key: "week_of_picnics", title: "Week of Picnics", detail: "Sort 7 days in a row.", systemImage: "flame.fill", metric: .streak, target: 7, tint: PicnicColor.orchid),
        AchievementDefinition(key: "monthly_ritual", title: "Monthly Ritual", detail: "Sort 30 days in a row.", systemImage: "calendar", metric: .streak, target: 30, tint: PicnicColor.pink),
        AchievementDefinition(key: "month_master", title: "Month Master", detail: "Sort every photo in a month.", systemImage: "checkmark.seal", metric: .fullMonths, target: 1),
        AchievementDefinition(key: "season_sweeper", title: "Season Sweeper", detail: "Finish 12 months.", systemImage: "sun.and.horizon", metric: .fullMonths, target: 12, tint: PicnicColor.lavender),
        AchievementDefinition(key: "decade_diver", title: "Decade Diver", detail: "Sort photos from 10 different years.", systemImage: "hourglass", metric: .yearsTouched, target: 10, tint: PicnicColor.lavender),
        AchievementDefinition(key: "basket_regular", title: "Basket Regular", detail: "Finish 5 daily baskets.", systemImage: "basket", metric: .baskets, target: 5),
        AchievementDefinition(key: "heart_collector", title: "Heart Collector", detail: "Favorite 25 photos.", systemImage: "heart", metric: .favorites, target: 25, tint: PicnicColor.favorite)
    ]

    static func definition(for key: String) -> AchievementDefinition? {
        all.first { $0.key == key }
    }
}

@MainActor
enum AchievementEngine {
    /// Updates stored progress and returns the achievements unlocked by this call.
    @discardableResult
    static func evaluate(stats: PicnicStats, context: ModelContext) -> [AchievementDefinition] {
        let stored = (try? context.fetch(FetchDescriptor<Achievement>())) ?? []
        var byKey: [String: Achievement] = [:]
        for achievement in stored {
            byKey[achievement.key] = achievement
        }

        var unlocked: [AchievementDefinition] = []
        var changed = false
        for definition in AchievementCatalog.all {
            let progress = definition.progress(in: stats)
            let record: Achievement
            if let existing = byKey[definition.key] {
                record = existing
            } else {
                record = Achievement(key: definition.key, progress: progress)
                context.insert(record)
                byKey[definition.key] = record
                changed = true
            }
            if abs(record.progress - progress) > 0.0001 {
                record.progress = progress
                changed = true
            }
            if progress >= 1, record.unlockedAt == nil {
                record.unlockedAt = Date()
                unlocked.append(definition)
                changed = true
            }
        }
        if changed {
            try? context.save()
        }
        return unlocked
    }
}

// MARK: - Toast host

/// Evaluates achievements when the app opens, after each deck closes and when the app becomes active,
/// and shows a toast for anything newly unlocked. Attach once near the root (`.achievementToasts()`).
private struct AchievementToastHost: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var current: AchievementDefinition?
    @State private var pending: [AchievementDefinition] = []

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let current {
                    AchievementToast(definition: current)
                        .padding(.horizontal, Spacing.screen)
                        .padding(.top, Spacing.xs)
                        .picnicTransition(.move(edge: .top).combined(with: .opacity))
                        .onTapGesture {
                            withPicnicAnimation(Motion.snappy) { self.current = nil }
                        }
                        .zIndex(10)
                }
            }
            .task {
                evaluate()
            }
            .onChange(of: appState.activeDeck == nil) { _, isClosed in
                if isClosed { evaluate() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { evaluate() }
            }
            .task(id: current?.key ?? "none|\(pending.count)") {
                if current != nil {
                    try? await Task.sleep(for: .seconds(3.2))
                    guard !Task.isCancelled else { return }
                    withPicnicAnimation(Motion.smooth) { current = nil }
                } else if !pending.isEmpty {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, current == nil, !pending.isEmpty else { return }
                    let next = pending.removeFirst()
                    Haptics.success()
                    withPicnicAnimation(Motion.bouncy) { current = next }
                }
            }
    }

    private func evaluate() {
        let stats = PicnicStats.load(from: modelContext, fullySortedMonths: MonthProgressModel.shared.fullySortedMonthCount)
        let unlocked = AchievementEngine.evaluate(stats: stats, context: modelContext)
        guard !unlocked.isEmpty else { return }
        // Show the three most impressive at most, so a first evaluation does not flood the screen.
        pending.append(contentsOf: unlocked.suffix(3))
    }
}

extension View {
    /// Shows achievement unlock toasts over this view.
    func achievementToasts() -> some View {
        modifier(AchievementToastHost())
    }
}

/// The unlock toast.
struct AchievementToast: View {
    let definition: AchievementDefinition

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: definition.systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(PicnicColor.onLime)
                .frame(width: 44, height: 44)
                .background(Circle().fill(definition.tint))
                .symbolEffect(.bounce, value: definition.key)
            VStack(alignment: .leading, spacing: 2) {
                Text("Achievement unlocked")
                    .picnicLabel()
                Text(definition.title)
                    .font(PicnicFont.display(24))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(definition.detail)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.sm)
        .padding(.trailing, Spacing.xs)
        .glassBackground(cornerRadius: Radius.md)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// One badge in the achievements grid.
struct AchievementBadge: View {
    let definition: AchievementDefinition
    let progress: Double
    let unlockedAt: Date?

    private var isUnlocked: Bool { unlockedAt != nil }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            ZStack {
                ProgressRing(progress: progress, lineWidth: 3, tint: definition.tint)
                Image(systemName: definition.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isUnlocked ? definition.tint : PicnicColor.textTertiary)
            }
            .frame(width: 60, height: 60)
            .saturation(isUnlocked ? 1 : 0.2)
            Text(definition.title)
                .font(PicnicFont.caption)
                .foregroundStyle(isUnlocked ? PicnicColor.textPrimary : PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(definition.title). \(definition.detail) \(isUnlocked ? "Unlocked" : "\(Int(progress * 100)) percent")")
    }
}

/// Full achievements list.
struct AchievementsView: View {
    @Query private var achievements: [Achievement]

    private var byKey: [String: Achievement] {
        Dictionary(achievements.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let stored = byKey
        let unlockedCount = AchievementCatalog.all.filter { stored[$0.key]?.unlockedAt != nil }.count
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                BigNumberHeader(value: "\(unlockedCount)/\(AchievementCatalog.all.count)", label: "Unlocked")
                ForEach(AchievementCatalog.all) { definition in
                    let record = stored[definition.key]
                    HStack(spacing: Spacing.md) {
                        AchievementBadge(definition: definition, progress: record?.progress ?? 0, unlockedAt: record?.unlockedAt)
                            .frame(width: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(definition.title)
                                .font(PicnicFont.display(24))
                                .foregroundStyle(PicnicColor.textPrimary)
                            Text(definition.detail)
                                .font(PicnicFont.subheadline)
                                .foregroundStyle(PicnicColor.textSecondary)
                            if let date = record?.unlockedAt {
                                Text("Unlocked \(date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(PicnicFont.caption)
                                    .foregroundStyle(definition.tint)
                            } else {
                                ProgressView(value: record?.progress ?? 0)
                                    .tint(definition.tint)
                            }
                        }
                    }
                    .glassCard(padding: Spacing.sm)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Achievements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
