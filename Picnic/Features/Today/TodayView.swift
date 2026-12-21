import Photos
import SwiftData
import SwiftUI

/// Today / Home tab (spec 6.2): greeting, this week's count, space freed, goal ring, the Picnic Basket hero, On This Day,
/// quick decks and "continue where you left off".
struct TodayView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" }) private var decidedRecords: [AssetRecord]
    @Query(sort: \SortSession.startedAt, order: .reverse) private var sessions: [SortSession]
    @Query private var cleanups: [CleanupEvent]
    @Query(sort: \DayBasket.day, order: .reverse) private var baskets: [DayBasket]

    @AppStorage(AppSettings.Key.dailyGoalCount) private var dailyGoal = DailyGoal.defaultValue

    @State private var isBuildingBasket = false
    @State private var onThisDay = OnThisDayInfo()
    @State private var screenshotCount = 0
    /// Which of today's basket photos are still in the library (keyed by the basket's IDs so a new basket reloads it).
    @State private var basketAvailability: (ids: [String], available: Set<String>)?

    private var progress: MonthProgressModel { MonthProgressModel.shared }
    private var shrinkLibrary: ShrinkLibraryModel { ShrinkLibraryModel.shared }

    /// Only when shrinking would make a real difference (a big win and at least 200 MB in total).
    private var showsShrinkTeaser: Bool {
        photos.authorization.canRead
            && shrinkLibrary.hasLoaded
            && shrinkLibrary.bigWinCount > 0
            && shrinkLibrary.potentialSavings >= 200_000_000
            && !ShrinkQueue.shared.isRunning
    }

    private var todaysBasket: DayBasket? {
        baskets.first { Calendar.current.isDateInToday($0.day) }
    }

    private var refreshKey: String {
        "\(photos.changeToken)|\(decidedRecords.count)|\(photos.authorization.canRead)"
    }

    private var basketRefreshKey: String {
        "\(photos.changeToken)|\(todaysBasket?.assetIDs.joined(separator: ",") ?? "")"
    }

    private func basketProgress(for basket: DayBasket?) -> BasketProgress? {
        guard let basket else { return nil }
        let available = basketAvailability.flatMap { $0.ids == basket.assetIDs ? $0.available : nil }
        return BasketProgress(basket: basket, available: available, records: decidedRecords)
    }

    var body: some View {
        let decided = Set(decidedRecords.map(\.assetID))
        let stats = PicnicStats.compute(records: decidedRecords, sessions: sessions, cleanups: cleanups, baskets: baskets)
        let basket = todaysBasket
        let basketProgress = basketProgress(for: basket)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header

                    if !photos.authorization.canRead {
                        PhotoAccessPrompt()
                    } else if photos.authorization == .limited {
                        LimitedAccessBanner()
                    }

                    HStack(alignment: .center) {
                        BigNumberHeader(value: "\(stats.sortedLastSevenDays)", label: "This week", size: 40)
                            .accessibilityLabel("\(stats.sortedLastSevenDays) photos sorted in the last 7 days")
                        Spacer()
                        BigNumberHeader(
                            value: ByteFormatter.string(stats.bytesFreed),
                            label: "Freed",
                            size: 30,
                            alignment: .center
                        )
                        Spacer()
                        GoalRing(done: stats.todaySorted, goal: max(1, dailyGoal), size: 76)
                    }
                    .padding(.vertical, Spacing.xs)

                    PicnicBasketCard(
                        basket: basket,
                        basketProgress: basketProgress,
                        isBuilding: isBuildingBasket,
                        canRead: photos.authorization.canRead
                    ) {
                        if let basket, let basketProgress {
                            Haptics.impact(.medium)
                            appState.openDeck(BasketService.deck(for: basket, progress: basketProgress))
                        }
                    } onBonusShuffle: {
                        Haptics.impact(.medium)
                        appState.openDeck(.randomShuffle())
                    }

                    if let item = continueItem() {
                        ContinueCard(title: item.title, detail: item.detail, progress: item.progress) {
                            appState.openDeck(item.deck)
                        }
                    }

                    OnThisDayCard(
                        assetIDs: onThisDay.previewIDs,
                        count: onThisDay.count,
                        oldestYearsAgo: onThisDay.yearsBack
                    ) {
                        appState.openDeck(.onThisDay(Date()))
                    }

                    if showsShrinkTeaser {
                        ShrinkTeaserCard(potentialSavings: shrinkLibrary.potentialSavings) {
                            Haptics.selection()
                            appState.selectedTab = .shrink
                        }
                    }

                    SectionHeader("Quick decks")
                    HStack(spacing: Spacing.sm) {
                        QuickDeckTile(
                            title: "Shuffle",
                            subtitle: "Random memories",
                            systemImage: "shuffle",
                            tint: PicnicColor.orchid
                        ) {
                            appState.openDeck(.randomShuffle())
                        }
                        QuickDeckTile(
                            title: "Screenshots",
                            subtitle: screenshotCount == 0 ? "All clear" : "\(screenshotCount) to sort",
                            systemImage: "camera.viewfinder",
                            tint: PicnicColor.lime
                        ) {
                            appState.openDeck(.screenshots)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.xxl)
            }
            .scrollIndicators(.hidden)
            .picnicBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Wordmark(size: 24)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.showArchive()
                    } label: {
                        Image(systemName: "archivebox")
                    }
                    .accessibilityLabel("Archive")
                }
            }
            .task(id: refreshKey) {
                await refresh(decided: decided)
            }
            .task(id: basketRefreshKey) {
                await refreshBasketAvailability()
            }
            .onChange(of: basketProgress?.isFinished) { _, finished in
                if finished == true, let basket, let basketProgress {
                    BasketService.updateCompletion(of: basket, progress: basketProgress, context: modelContext)
                }
            }
            .task(id: photos.authorization) {
                await buildBasketIfNeeded()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(greeting)
                .picnicLabel()
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                .font(PicnicFont.display(44, italic: true))
                .tracking(-0.5)
                .foregroundStyle(PicnicColor.textPrimary)
        }
        .padding(.top, Spacing.xs)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Hello, night owl"
        }
    }

    // MARK: Continue

    private struct ContinueItem {
        let title: String
        let detail: String
        let progress: Double
        let deck: DeckSource
    }

    private func continueItem() -> ContinueItem? {
        if let session = sessions.first(where: { $0.deckKind == .month && $0.sortedCount > 0 }),
           let key = session.deckRef,
           let month = YearMonth(key: key),
           let monthProgress = progress.progress(for: month),
           !monthProgress.isComplete {
            return ContinueItem(
                title: month.title,
                detail: "\(monthProgress.remaining) left \u{00B7} \(Int((monthProgress.fraction * 100).rounded()))% sorted",
                progress: monthProgress.fraction,
                deck: .month(month)
            )
        }
        if let month = progress.inProgressMonth {
            return ContinueItem(
                title: month.month.title,
                detail: "\(month.remaining) left \u{00B7} \(Int((month.fraction * 100).rounded()))% sorted",
                progress: month.fraction,
                deck: .month(month.month)
            )
        }
        return nil
    }

    // MARK: Loading

    private func refresh(decided: Set<String>) async {
        if let basket = todaysBasket, let basketProgress = basketProgress(for: basket) {
            BasketService.updateCompletion(of: basket, progress: basketProgress, context: modelContext)
        }
        guard photos.authorization.canRead else {
            onThisDay = OnThisDayInfo()
            screenshotCount = 0
            return
        }
        let library = photos
        let info = await Task.detached(priority: .userInitiated) { () -> (OnThisDayInfo, Int) in
            let memories = library.fetchOnThisDay(Date())
            let years = memories.compactMap { $0.creationDate }.map { Calendar.current.component(.year, from: $0) }
            let thisYear = Calendar.current.component(.year, from: Date())
            let summary = OnThisDayInfo(
                previewIDs: memories.prefix(4).map(\.localIdentifier),
                count: memories.count,
                yearsBack: years.min().map { thisYear - $0 }
            )
            let screenshots = library.fetchScreenshots().filter { !decided.contains($0.localIdentifier) }.count
            return (summary, screenshots)
        }.value
        onThisDay = info.0
        screenshotCount = info.1
        await progress.refresh(photos: photos, decided: decided)
    }

    private func refreshBasketAvailability() async {
        guard let basket = todaysBasket, photos.authorization.canRead else {
            basketAvailability = nil
            return
        }
        let ids = basket.assetIDs
        let available = await BasketService.loadAvailableIDs(in: basket, photos: photos)
        basketAvailability = (ids, available)
    }

    private func buildBasketIfNeeded() async {
        guard photos.authorization.canRead, todaysBasket == nil, !isBuildingBasket else { return }
        isBuildingBasket = true
        _ = await BasketService.ensureTodaysBasket(context: modelContext, photos: photos)
        isBuildingBasket = false
    }
}

/// Preview data for the On This Day card.
struct OnThisDayInfo: Equatable {
    var previewIDs: [String] = []
    var count: Int = 0
    var yearsBack: Int?
}

#Preview {
    TodayView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
