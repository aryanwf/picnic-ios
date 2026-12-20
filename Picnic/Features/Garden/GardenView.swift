import SwiftData
import SwiftUI

/// Garden of Memories (spec N9): the full-screen living scene, what grows it, and achievements.
struct GardenView: View {
    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" || $0.isFavorite }) private var records: [AssetRecord]
    @Query private var sessions: [SortSession]
    @Query private var cleanups: [CleanupEvent]
    @Query private var baskets: [DayBasket]
    @Query private var achievements: [Achievement]

    private var stats: PicnicStats {
        PicnicStats.compute(
            records: records,
            sessions: sessions,
            cleanups: cleanups,
            baskets: baskets,
            unlockedAchievements: achievements.filter { $0.unlockedAt != nil }.count,
            fullySortedMonths: MonthProgressModel.shared.fullySortedMonthCount
        )
    }

    var body: some View {
        let current = stats
        let garden = GardenState(stats: current)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                GardenScene(state: garden)
                    .frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                            .strokeBorder(PicnicColor.stroke, lineWidth: 1)
                    }

                Text(garden.caption)
                    .font(PicnicFont.display(26, italic: true))
                    .foregroundStyle(PicnicColor.textPrimary)

                VStack(spacing: 0) {
                    GardenLegendRow(systemImage: "camera.macro", tint: PicnicColor.pink, title: "Flowers", value: "\(garden.flowers)",
                                    detail: "One for every 40 photos sorted, three for every finished month.")
                    Divider().overlay(PicnicColor.stroke)
                    GardenLegendRow(systemImage: "tree", tint: PicnicColor.keep, title: "Trees", value: "\(garden.trees)",
                                    detail: "Each gigabyte freed grows a tree.")
                    Divider().overlay(PicnicColor.stroke)
                    GardenLegendRow(systemImage: "lightbulb.max", tint: PicnicColor.lime, title: "Lanterns", value: "\(garden.lanterns)",
                                    detail: "Your streak lights the lanterns, up to ten.")
                    Divider().overlay(PicnicColor.stroke)
                    GardenLegendRow(systemImage: "sparkles", tint: PicnicColor.orchid, title: "Fireflies", value: "\(garden.fireflies)",
                                    detail: "Achievements bring fireflies.")
                }
                .glassCard(padding: Spacing.sm)

                SectionHeader(title: "Achievements") {
                    NavigationLink("See all") { AchievementsView() }
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.lime)
                }
                AchievementGrid(stats: current, achievements: achievements)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Garden")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GardenLegendRow: View {
    let systemImage: String
    let tint: Color
    let title: String
    let value: String
    let detail: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(detail)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer()
            Text(value)
                .font(PicnicFont.display(28))
                .foregroundStyle(PicnicColor.textPrimary)
                .monospacedDigit()
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

/// A 4-column grid of achievement badges (live progress from stats, unlock dates from SwiftData).
struct AchievementGrid: View {
    let stats: PicnicStats
    let achievements: [Achievement]
    var limit: Int? = nil

    var body: some View {
        let stored = Dictionary(achievements.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let definitions = limit.map { Array(AchievementCatalog.all.prefix($0)) } ?? AchievementCatalog.all
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: Spacing.md) {
            ForEach(definitions) { definition in
                AchievementBadge(
                    definition: definition,
                    progress: stored[definition.key]?.unlockedAt != nil ? 1 : definition.progress(in: stats),
                    unlockedAt: stored[definition.key]?.unlockedAt
                )
            }
        }
    }
}

#Preview {
    NavigationStack { GardenView() }
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
