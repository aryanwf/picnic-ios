import SwiftUI

/// "Your life in photos": photos per year rising one bar at a time, with big serif numbers.
struct OnboardingYearsReveal: View {
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false

    @State private var years: [YearSummary] = []
    @State private var isLoading = true
    @State private var revealed = 0
    @State private var runningTotal = 0

    private var reduced: Bool { systemReduceMotion || gentleMode }
    private var peak: Int { max(1, years.map(\.assetCount).max() ?? 1) }
    private var focusYear: YearSummary? {
        guard revealed > 0, revealed <= years.count else { return nil }
        return years[revealed - 1]
    }
    private var biggestYear: YearSummary? { years.max { $0.assetCount < $1.assetCount } }
    private var isDone: Bool { !years.isEmpty && revealed >= years.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Your life in photos")
                    .picnicLabel()
                Text(runningTotal.formatted())
                    .font(PicnicFont.display(76))
                    .tracking(-1)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .contentTransition(.numericText(value: Double(runningTotal)))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("photos & videos")
                    .font(PicnicFont.display(28, italic: true))
                    .foregroundStyle(PicnicColor.textSecondary)
            }

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if years.isEmpty {
                Text("Your library is empty for now. Every photo you take from here on gets a picnic.")
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
            } else {
                bars
                    .frame(height: 220)
                caption
                    .frame(minHeight: 60, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            await load()
        }
    }

    private var bars: some View {
        let showEvery = years.count > 12 ? 3 : (years.count > 7 ? 2 : 1)
        return HStack(alignment: .bottom, spacing: years.count > 14 ? 3 : 6) {
            ForEach(Array(years.enumerated()), id: \.element.id) { index, year in
                let isShown = index < revealed
                let isFocus = index == revealed - 1
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isFocus || (isDone && year.year == biggestYear?.year)
                              ? AnyShapeStyle(PicnicColor.lime)
                              : AnyShapeStyle(LinearGradient(colors: [PicnicColor.lavender, PicnicColor.violet], startPoint: .top, endPoint: .bottom)))
                        .frame(height: isShown ? max(6, 170 * CGFloat(year.assetCount) / CGFloat(peak)) : 4)
                        .opacity(isShown ? 1 : 0.25)
                    Text(verbatim: (index % showEvery == 0 || index == years.count - 1) ? "'" + String(String(year.year).suffix(2)) : " ")
                        .font(PicnicFont.caption)
                        .foregroundStyle(isFocus ? PicnicColor.lime : PicnicColor.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(years.map { "\($0.year): \($0.assetCount)" }.joined(separator: ", "))
    }

    @ViewBuilder
    private var caption: some View {
        if isDone, let biggest = biggestYear {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: String(biggest.year))
                    .font(PicnicFont.display(40, italic: true))
                    .foregroundStyle(PicnicColor.lime)
                Text("was your biggest year, with \(biggest.assetCount.formatted()) moments. Let's give them a picnic.")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            .transition(.opacity)
        } else if let focus = focusYear {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(verbatim: String(focus.year))
                    .font(PicnicFont.display(40))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .contentTransition(.numericText(value: Double(focus.year)))
                Text("\(focus.assetCount.formatted()) photos")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
    }

    private func load() async {
        guard photos.authorization.canRead else {
            isLoading = false
            return
        }
        let loaded = await photos.loadYearSummaries()
        years = loaded
        isLoading = false
        guard !loaded.isEmpty else { return }

        if reduced {
            revealed = loaded.count
            runningTotal = loaded.reduce(0) { $0 + $1.assetCount }
            return
        }
        let step = min(0.35, 2.4 / Double(loaded.count))
        try? await Task.sleep(for: .milliseconds(350))
        for (index, year) in loaded.enumerated() {
            guard !Task.isCancelled else { return }
            withAnimation(Motion.bouncy) {
                revealed = index + 1
                runningTotal += year.assetCount
            }
            Haptics.impact(.light, intensity: 0.4 + 0.6 * CGFloat(year.assetCount) / CGFloat(max(1, loaded.map(\.assetCount).max() ?? 1)))
            try? await Task.sleep(for: .seconds(step))
        }
        Haptics.success()
    }
}
