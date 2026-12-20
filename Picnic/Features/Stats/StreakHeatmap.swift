import SwiftUI

/// A GitHub-style calendar heatmap of photos sorted per day (columns are weeks, rows are weekdays).
struct StreakHeatmap: View {
    let sortedPerDay: [Date: Int]
    var weeks: Int = 20
    /// The count that gives full intensity.
    var fullAt: Int = 25
    var cell: CGFloat = 13
    var spacing: CGFloat = 3

    private var calendar: Calendar { Calendar.current }

    /// Columns of 7 days each (nil = after today), oldest week first.
    private var columns: [[Date?]] {
        let today = calendar.startOfDay(for: Date())
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let firstWeek = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) else { return [] }
        return (0..<weeks).map { week -> [Date?] in
            (0..<7).map { day -> Date? in
                guard let date = calendar.date(byAdding: .day, value: week * 7 + day, to: firstWeek) else { return nil }
                let start = calendar.startOfDay(for: date)
                return start > today ? nil : start
            }
        }
    }

    var body: some View {
        let grid = columns
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(grid.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: spacing) {
                            ForEach(0..<7, id: \.self) { index in
                                cellView(week[index])
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)

            HStack(spacing: 4) {
                Text("Less")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textTertiary)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color(for: level))
                        .frame(width: 10, height: 10)
                }
                Text("More")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity over the last \(weeks) weeks: \(activeDayCount) active days")
    }

    private var activeDayCount: Int {
        sortedPerDay.values.filter { $0 > 0 }.count
    }

    @ViewBuilder
    private func cellView(_ date: Date?) -> some View {
        if let date {
            let count = sortedPerDay[date] ?? 0
            let level = count == 0 ? 0 : min(1, 0.25 + 0.75 * Double(count) / Double(max(1, fullAt)))
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color(for: level))
                .overlay {
                    if calendar.isDateInToday(date) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(PicnicColor.textPrimary.opacity(0.6), lineWidth: 1)
                    }
                }
                .frame(width: cell, height: cell)
        } else {
            Color.clear.frame(width: cell, height: cell)
        }
    }

    private func color(for level: Double) -> Color {
        level <= 0 ? PicnicColor.stroke : PicnicColor.lime.opacity(level)
    }
}
