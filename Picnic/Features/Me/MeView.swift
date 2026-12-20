import SwiftData
import SwiftUI

/// Me tab (spec 6.7): big numbers, the Garden of Memories, stats, achievements and links to
/// Archive, Rewind, Keepsake, Video Shrink and Settings.
struct MeView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" || $0.isFavorite }) private var records: [AssetRecord]
    @Query private var sessions: [SortSession]
    @Query private var cleanups: [CleanupEvent]
    @Query private var baskets: [DayBasket]
    @Query private var achievements: [Achievement]

    @AppStorage(AppSettings.Key.dailyGoalCount) private var dailyGoal = DailyGoal.defaultValue

    private var progress: MonthProgressModel { MonthProgressModel.shared }

    private var refreshKey: String {
        "\(photos.changeToken)|\(records.count)|\(photos.authorization.canRead)"
    }

    var body: some View {
        let stats = PicnicStats.compute(
            records: records,
            sessions: sessions,
            cleanups: cleanups,
            baskets: baskets,
            unlockedAchievements: achievements.filter { $0.unlockedAt != nil }.count,
            fullySortedMonths: progress.fullySortedMonthCount
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header(stats)
                    gardenCard(stats)
                    StatsSummaryGrid(stats: stats)

                    NavigationLink {
                        StatsView()
                    } label: {
                        statsTeaser(stats)
                    }
                    .buttonStyle(.plain)

                    SectionHeader(title: "Achievements") {
                        NavigationLink("See all") { AchievementsView() }
                            .font(PicnicFont.subheadline)
                            .foregroundStyle(PicnicColor.lime)
                    }
                    AchievementGrid(stats: stats, achievements: achievements, limit: 8)
                        .glassCard()

                    SectionHeader("Tools")
                    toolsList
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.xxl)
            }
            .scrollIndicators(.hidden)
            .picnicBackground()
            .navigationTitle("Me")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .task(id: refreshKey) {
                modelContext.syncStreak(with: stats)
                let decided = Set(records.filter { $0.decision != .undecided }.map(\.assetID))
                await progress.refresh(photos: photos, decided: decided)
            }
        }
    }

    private func header(_ stats: PicnicStats) -> some View {
        HStack(alignment: .top) {
            BigNumberHeader(value: "\(stats.sortedCount)", label: "Sorted", size: 44)
            Spacer()
            BigNumberHeader(value: ByteFormatter.string(stats.bytesFreed), label: "Freed", size: 44, alignment: .center, accent: PicnicColor.lime)
            Spacer()
            BigNumberHeader(value: "\(stats.currentStreak)", label: "Streak", size: 44, alignment: .trailing)
        }
    }

    private func gardenCard(_ stats: PicnicStats) -> some View {
        let garden = GardenState(stats: stats)
        return NavigationLink {
            GardenView()
        } label: {
            ZStack(alignment: .bottomLeading) {
                GardenScene(state: garden)
                    .frame(height: 220)
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Garden of Memories")
                        .font(PicnicFont.display(28))
                        .foregroundStyle(Color.white)
                    Text(garden.caption)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(2)
                }
                .padding(Spacing.md)
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(PicnicColor.stroke, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func statsTeaser(_ stats: PicnicStats) -> some View {
        let week = stats.dailySeries(days: 7)
        let peak = max(1, week.map(\.count).max() ?? 1)
        return HStack(alignment: .bottom, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This week")
                    .picnicLabel()
                Text("\(week.reduce(0) { $0 + $1.count }) sorted")
                    .font(PicnicFont.display(28))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text("Keep rate \(Int((stats.keepRatio * 100).rounded()))%")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(week) { day in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(day.count >= dailyGoal ? PicnicColor.lime : PicnicColor.lavender.opacity(day.count == 0 ? 0.25 : 0.8))
                        .frame(width: 10, height: max(4, 54 * CGFloat(day.count) / CGFloat(peak)))
                }
            }
            Image(systemName: "chevron.right")
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .contentShape(Rectangle())
    }

    private var toolsList: some View {
        VStack(spacing: 0) {
            Button {
                appState.showArchive()
            } label: {
                MeToolRow(title: "Archive", subtitle: "Review and empty", systemImage: "archivebox", tint: PicnicColor.archive)
            }
            .buttonStyle(.plain)
            divider
            NavigationLink { RewindPlayerView() } label: {
                MeToolRow(title: "Rewind", subtitle: "A reel of your keepers", systemImage: "play.rectangle.on.rectangle", tint: PicnicColor.orchid)
            }
            .buttonStyle(.plain)
            divider
            NavigationLink { KeepsakeEditorView() } label: {
                MeToolRow(title: "Keepsake", subtitle: "Turn a memory into a card", systemImage: "photo.artframe", tint: PicnicColor.pink)
            }
            .buttonStyle(.plain)
            divider
            NavigationLink { VideoShrinkView() } label: {
                MeToolRow(title: "Video Shrink", subtitle: "Make big videos smaller", systemImage: "arrow.down.right.and.arrow.up.left", tint: PicnicColor.lavender)
            }
            .buttonStyle(.plain)
            divider
            NavigationLink { SettingsView() } label: {
                MeToolRow(title: "Settings", subtitle: "Reminders, appearance, privacy", systemImage: "gearshape", tint: PicnicColor.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .glassCard(padding: Spacing.sm)
    }

    private var divider: some View {
        Divider().overlay(PicnicColor.stroke).padding(.leading, 48)
    }
}

private struct MeToolRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(tint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(subtitle)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
    }
}

#Preview {
    MeView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
