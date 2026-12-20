import Charts
import SwiftData
import SwiftUI

/// Stats: photos sorted, bytes freed, keep/archive ratio, daily sorting chart and streak heatmap.
struct StatsView: View {
    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" || $0.isFavorite }) private var records: [AssetRecord]
    @Query private var sessions: [SortSession]
    @Query private var cleanups: [CleanupEvent]
    @Query private var baskets: [DayBasket]

    @AppStorage(AppSettings.Key.dailyGoalCount) private var dailyGoal = DailyGoal.defaultValue
    @State private var range: ChartRange = .month

    enum ChartRange: String, CaseIterable, Identifiable {
        case week, month, quarter
        var id: String { rawValue }
        var days: Int {
            switch self {
            case .week: return 7
            case .month: return 30
            case .quarter: return 90
            }
        }
        var title: String {
            switch self {
            case .week: return "7D"
            case .month: return "30D"
            case .quarter: return "90D"
            }
        }
    }

    var body: some View {
        let stats = PicnicStats.compute(records: records, sessions: sessions, cleanups: cleanups, baskets: baskets)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                StatsSummaryGrid(stats: stats)
                sortingChart(stats)
                ratioCard(stats)
                streakCard(stats)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Sorting per day

    private func sortingChart(_ stats: PicnicStats) -> some View {
        let series = stats.dailySeries(days: range.days)
        let total = series.reduce(0) { $0 + $1.count }
        let sessionTotal = series.reduce(0) { $0 + (stats.sessionsPerDay[$1.day] ?? 0) }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sessions")
                        .picnicLabel()
                    Text("\(total) sorted")
                        .font(PicnicFont.display(30))
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text("\(sessionTotal) session\(sessionTotal == 1 ? "" : "s") in \(range.days) days")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(ChartRange.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            Chart {
                ForEach(series) { item in
                    BarMark(
                        x: .value("Day", item.day, unit: .day),
                        y: .value("Sorted", item.count)
                    )
                    .foregroundStyle(item.count >= dailyGoal ? PicnicColor.lime : PicnicColor.lavender)
                    .cornerRadius(3)
                }
                RuleMark(y: .value("Goal", dailyGoal))
                    .foregroundStyle(PicnicColor.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal")
                            .font(PicnicFont.caption)
                            .foregroundStyle(PicnicColor.textTertiary)
                    }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(PicnicColor.stroke)
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(PicnicColor.stroke)
                    AxisValueLabel()
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
            .frame(height: 200)
            .picnicAnimation(Motion.smooth, value: range)
        }
        .glassCard()
    }

    // MARK: Keep / archive

    private func ratioCard(_ stats: PicnicStats) -> some View {
        let slices: [RatioSlice] = [
            RatioSlice(name: "Kept", count: stats.keptCount, color: PicnicColor.keep),
            RatioSlice(name: "Archived", count: stats.archivedCount, color: PicnicColor.archive),
            RatioSlice(name: "Later", count: stats.laterCount, color: PicnicColor.lavender)
        ]
        let hasData = slices.contains { $0.count > 0 }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Keep vs archive")
                .picnicLabel()
            HStack(spacing: Spacing.lg) {
                ZStack {
                    if hasData {
                        Chart(slices) { slice in
                            SectorMark(
                                angle: .value("Count", slice.count),
                                innerRadius: .ratio(0.62),
                                angularInset: 2
                            )
                            .cornerRadius(4)
                            .foregroundStyle(slice.color)
                        }
                    } else {
                        Circle().stroke(PicnicColor.stroke, lineWidth: 16)
                    }
                    VStack(spacing: 0) {
                        Text("\(Int((stats.keepRatio * 100).rounded()))%")
                            .font(PicnicFont.display(28))
                            .foregroundStyle(PicnicColor.textPrimary)
                        Text("kept")
                            .font(PicnicFont.caption)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
                .frame(width: 130, height: 130)

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(slices) { slice in
                        HStack(spacing: Spacing.xs) {
                            Circle().fill(slice.color).frame(width: 10, height: 10)
                            Text(slice.name)
                                .font(PicnicFont.subheadline)
                                .foregroundStyle(PicnicColor.textSecondary)
                            Spacer()
                            Text("\(slice.count)")
                                .font(PicnicFont.number(16))
                                .foregroundStyle(PicnicColor.textPrimary)
                        }
                    }
                }
            }
        }
        .glassCard()
    }

    // MARK: Streak

    private func streakCard(_ stats: PicnicStats) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                BigNumberHeader(value: "\(stats.currentStreak)", label: "Day streak", size: 36)
                Spacer()
                BigNumberHeader(value: "\(stats.longestStreak)", label: "Longest", size: 36, alignment: .trailing)
            }
            StreakHeatmap(sortedPerDay: stats.sortedPerDay, fullAt: max(1, dailyGoal))
        }
        .glassCard()
    }
}

private struct RatioSlice: Identifiable {
    let name: String
    let count: Int
    let color: Color
    var id: String { name }
}

/// The 2x2 big-number grid used on Stats and Me.
struct StatsSummaryGrid: View {
    let stats: PicnicStats

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            tile(value: "\(stats.sortedCount)", label: "Photos sorted", systemImage: "rectangle.stack", tint: PicnicColor.lime)
            tile(value: ByteFormatter.string(stats.bytesFreed), label: "Freed", systemImage: "externaldrive", tint: PicnicColor.keep)
            tile(value: ByteFormatter.string(stats.archivedBytes), label: "In archive", systemImage: "archivebox", tint: PicnicColor.archive)
            tile(value: "\(stats.sessionCount)", label: "Sessions", systemImage: "timer", tint: PicnicColor.orchid)
        }
    }

    private func tile(value: String, label: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(PicnicFont.display(30))
                .foregroundStyle(PicnicColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label)
                .picnicLabel()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { StatsView() }
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
