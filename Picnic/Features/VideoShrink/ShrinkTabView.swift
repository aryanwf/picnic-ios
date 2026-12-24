import Photos
import SwiftData
import SwiftUI

/// The Shrink tab: the biggest space wins in the library, as a first-class feature rather than a tool row.
/// Tapping a video opens `VideoShrinkDetailView` for custom quality and trim. Several can be shrunk in one run
/// through `ShrinkQueue`.
struct ShrinkTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    /// Shrink copies, for the "Freed by shrinking" total.
    @Query(filter: #Predicate<AssetRecord> { $0.shrunkFromAssetID != nil }) private var shrunkCopies: [AssetRecord]

    @State private var pageSize = ShrinkTabView.pageStep
    @State private var sort: ShrinkSort = .savings
    @State private var filter: ShrinkFilter = .all
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var route: Route?
    @State private var liveMode: LivePhotoShrinkMode = .recommended

    private static let pageStep = 40

    private var library: ShrinkLibraryModel { ShrinkLibraryModel.shared }
    private var liveLibrary: LivePhotoLibraryModel { LivePhotoLibraryModel.shared }
    private var queue: ShrinkQueue { ShrinkQueue.shared }

    /// Re-measures the Live Photos (from the cache, so it's cheap) after library and access changes.
    private var liveRefreshKey: String {
        "\(photos.changeToken)|\(photos.authorization.canRead)|\(photos.authorization == .limited)"
    }

    /// The tab's one sheet. Switching the route swaps the sheet, so the queue sheet can turn into the summary.
    enum Route: Identifiable {
        case batch(ShrinkBatchRequest)
        case liveBatch(LivePhotoBatchRequest)
        case queue
        case summary(ShrinkQueue.Summary)

        var id: String {
            switch self {
            case .batch(let request): return "batch-\(request.id)"
            case .liveBatch(let request): return "live-batch-\(request.id)"
            case .queue: return "queue"
            case .summary(let summary): return "summary-\(summary.id)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            content
                .picnicBackground()
                .navigationTitle("Shrink")
                .navigationDestination(for: ShrinkVideoItem.self) { item in
                    VideoShrinkDetailView(item: item)
                }
                .navigationDestination(for: LivePhotoItem.self) { item in
                    LivePhotoShrinkDetailView(item: item, mode: liveMode)
                }
                .navigationDestination(for: LivePhotoListRoute.self) { listRoute in
                    LivePhotoListView(mode: listRoute.mode)
                }
                .toolbar { toolbar }
                .safeAreaInset(edge: .bottom) { selectionBar }
        }
        .task(id: liveRefreshKey) {
            if liveLibrary.hasLoaded {
                // Library changes often come in bursts (a save, then iCloud updates), so let them settle.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { return }
            }
            await liveLibrary.refresh(photos: photos, context: modelContext)
        }
        .sheet(item: $route) { route in
            Group {
                switch route {
                case .batch(let request):
                    ShrinkBatchSheet(request: request) {
                        endSelection()
                    }
                case .liveBatch(let request):
                    LivePhotoBatchSheet(request: request)
                case .queue:
                    ShrinkQueueSheet()
                case .summary(let summary):
                    ShrinkSummarySheet(summary: summary)
                }
            }
            .environment(photos)
            .environment(appState)
        }
        .onChange(of: queue.summary?.id) { _, _ in showSummaryIfReady() }
        .onChange(of: appState.selectedTab) { _, _ in showSummaryIfReady() }
        .onAppear { showSummaryIfReady() }
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        if !photos.authorization.canRead {
            ScrollView {
                PhotoAccessPrompt()
                    .padding(.horizontal, Spacing.screen)
                    .padding(.top, Spacing.md)
            }
        } else if !library.hasLoaded && library.items.isEmpty {
            measuringState
        } else if library.hasLoaded && library.total == 0 && liveLibrary.hasLoaded && liveLibrary.total == 0 {
            ShrinkEmptyState(
                title: "No videos yet",
                systemImage: "film",
                message: photos.authorization == .limited
                    ? "Picnic can only see the photos you picked, and none of them are videos."
                    : "Record a few and Picnic will show which ones are worth shrinking."
            )
        } else {
            scrollContent
        }
    }

    private var measuringState: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
                .tint(PicnicColor.lime)
            Text(library.total > 0 ? "Measuring \(library.measured) of \(library.total) videos" : "Finding your videos")
                .font(PicnicFont.callout)
                .monospacedDigit()
                .foregroundStyle(PicnicColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var scrollContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                if photos.authorization == .limited {
                    LimitedAccessBanner()
                        .padding(.bottom, Spacing.sm)
                }

                if queue.isRunning {
                    ShrinkLiveCard { route = .queue }
                        .padding(.bottom, Spacing.sm)
                        .picnicTransition(.move(edge: .top).combined(with: .opacity))
                }

                ShrinkHeroHeader(
                    potentialSavings: library.potentialSavings,
                    videoCount: library.savingCount,
                    libraryVideoBytes: library.libraryVideoBytes,
                    freedSoFar: shrunkCopies.shrinkSavedTotal,
                    measuring: library.hasLoaded ? nil : (done: library.measured, total: library.total)
                )
                .padding(.bottom, Spacing.sm)
                StorageShrinkLink()

                if library.isAllTidy {
                    ShrinkAllTidyCard(hiddenCount: library.hiddenCopyCount + library.shrunkOriginalCount)
                        .padding(.bottom, Spacing.sm)
                }

                if !library.biggestWins.isEmpty && !isSelecting {
                    biggestWinsSection
                }
                if !library.recent.isEmpty && !isSelecting {
                    recentSection
                }
                if !isSelecting {
                    LivePhotoShrinkSection(mode: $liveMode, isLimited: photos.authorization == .limited) { request in
                        route = .liveBatch(request)
                    }
                }

                if !library.items.isEmpty {
                    allVideosSection
                }
                hiddenFootnote
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
            .picnicAnimation(Motion.smooth, value: queue.isRunning)
        }
        .scrollIndicators(.hidden)
        .onChange(of: sort) { _, _ in pageSize = Self.pageStep }
        .onChange(of: filter) { _, _ in pageSize = Self.pageStep }
        .refreshable {
            await library.refresh(photos: photos, context: modelContext, force: true)
            await liveLibrary.refresh(photos: photos, context: modelContext, force: true)
        }
    }

    // MARK: Biggest wins

    /// Everything over the big-win threshold, biggest saving first (or the cards shown, when none is that big).
    private var shrinkAllBatch: [ShrinkVideoItem] {
        let big = library.items.filter(\.isBigWin).sorted { $0.estimatedSaving > $1.estimatedSaving }
        return big.isEmpty ? library.biggestWins : big
    }

    private var biggestWinsSection: some View {
        let wins = library.biggestWins
        let batch = shrinkAllBatch.filter { !queue.contains($0.id) }
        let batchSaving = batch.reduce(Int64(0)) { $0 + $1.estimatedSaving }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader(title: "Biggest wins") {
                Text("Tap a video for quality and trim")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(wins) { item in
                        ShrinkWinCard(
                            item: item,
                            traits: library.traits[item.id],
                            state: queue.state(for: item.id)
                        ) {
                            Haptics.impact(.medium)
                            queue.enqueue([item], preset: .recommended, context: modelContext)
                        }
                        .containerRelativeFrame(.horizontal) { length, _ in length * 0.86 }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, Spacing.screen, for: .scrollContent)
            .padding(.horizontal, -Spacing.screen)

            if batch.count > 1 {
                Button {
                    route = .batch(ShrinkBatchRequest(items: batch))
                } label: {
                    Label(
                        "Shrink all \(batch.count) · ≈ \(ByteFormatter.string(batchSaving))",
                        systemImage: "square.stack.3d.down.right"
                    )
                    .monospacedDigit()
                }
                .buttonStyle(.picnicSecondary)
                .accessibilityLabel("Shrink all \(batch.count) biggest wins, saves about \(ByteFormatter.spoken(batchSaving))")
            }
        }
        .padding(.bottom, Spacing.md)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Recently recorded")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(library.recent) { item in
                        ShrinkCompactCard(item: item, traits: library.traits[item.id])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, Spacing.screen, for: .scrollContent)
            .padding(.horizontal, -Spacing.screen)
        }
        .padding(.bottom, Spacing.md)
    }

    // MARK: All videos

    /// Rows are direct children of the outer lazy stack, so long lists stay lazy.
    @ViewBuilder
    private var allVideosSection: some View {
        let list = library.list(sort: sort, filter: filter)
        SectionHeader(title: "All videos") { sortMenu }
            .padding(.top, Spacing.sm)
        filterChips
        if filter.needsTraits {
            traitsNote
        }
        if list.isEmpty {
            Text(filter == .all ? "No videos left to shrink." : "No \(filter.title) videos to shrink.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: Radius.md)
        }
        ForEach(list.prefix(pageSize)) { item in
            row(for: item)
        }
        if list.count > pageSize {
            Button("Show \(min(Self.pageStep, list.count - pageSize)) more") {
                pageSize += Self.pageStep
            }
            .buttonStyle(.picnicSecondary)
        }
    }

    @ViewBuilder
    private func row(for item: ShrinkVideoItem) -> some View {
        if isSelecting {
            let selected = selection.contains(item.id)
            Button {
                Haptics.selection()
                if selected {
                    selection.remove(item.id)
                } else {
                    selection.insert(item.id)
                }
            } label: {
                ShrinkVideoRow(item: item, traits: library.traits[item.id], isSelected: selected)
            }
            .buttonStyle(.plain)
            .disabled(queue.contains(item.id))
        } else {
            NavigationLink(value: item) {
                ShrinkVideoRow(item: item, traits: library.traits[item.id])
            }
            .buttonStyle(.plain)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(ShrinkSort.allCases) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
        } label: {
            Label(sort.title, systemImage: "arrow.up.arrow.down")
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.lime)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityLabel("Sort videos")
        .accessibilityValue(sort.title)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(ShrinkFilter.allCases) { option in
                    Button {
                        Haptics.selection()
                        withPicnicAnimation { filter = option }
                    } label: {
                        Text(option.title)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.picnicChip(selected: filter == option))
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.screen)
        }
        .padding(.horizontal, -Spacing.screen)
        .accessibilityLabel("Video format")
    }

    @ViewBuilder
    private var traitsNote: some View {
        if library.isProbing {
            HStack(spacing: Spacing.xs) {
                ProgressView()
                    .controlSize(.small)
                    .tint(PicnicColor.lime)
                Text("Checking frame rate and HDR for your largest videos…")
            }
            .font(PicnicFont.footnote)
            .foregroundStyle(PicnicColor.textTertiary)
        } else if library.items.count > ShrinkLibraryModel.probeLimit {
            Text("Frame rate and HDR are checked for your \(ShrinkLibraryModel.probeLimit) largest videos.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
        }
    }

    @ViewBuilder
    private var hiddenFootnote: some View {
        let hidden = library.hiddenCopyCount + library.shrunkOriginalCount
        if hidden > 0 {
            Label(
                hidden == 1 ? "1 already-shrunk video is hidden" : "\(hidden) already-shrunk videos and copies are hidden",
                systemImage: AppTab.shrinkSymbol
            )
            .font(PicnicFont.footnote)
            .foregroundStyle(PicnicColor.textTertiary)
            .padding(.top, Spacing.sm)
        }
    }

    // MARK: Selection

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if photos.authorization.canRead && !library.items.isEmpty {
                Button(isSelecting ? "Done" : "Select") {
                    withPicnicAnimation(Motion.smooth) {
                        if isSelecting {
                            endSelection()
                        } else {
                            isSelecting = true
                        }
                    }
                }
                .accessibilityHint(isSelecting ? "Leaves selection mode." : "Pick several videos to shrink in one go.")
            }
        }
    }

    private var selectedItems: [ShrinkVideoItem] {
        library.items.filter { selection.contains($0.id) }
    }

    @ViewBuilder
    private var selectionBar: some View {
        if isSelecting {
            let items = selectedItems
            let title = selectionTitle(for: items)
            VStack(spacing: Spacing.xs) {
                Button {
                    route = .batch(ShrinkBatchRequest(items: items))
                } label: {
                    Label(title, systemImage: AppTab.shrinkSymbol)
                        .monospacedDigit()
                }
                .buttonStyle(.picnicPrimary)
                .disabled(items.isEmpty)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.sm)
            .background(.ultraThinMaterial)
            .picnicTransition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func selectionTitle(for items: [ShrinkVideoItem]) -> String {
        guard !items.isEmpty else { return "Select videos to shrink" }
        let saving = ByteFormatter.string(items.reduce(Int64(0)) { $0 + $1.estimatedSaving })
        return items.count == 1 ? "Shrink 1 video · ≈ \(saving)" : "Shrink \(items.count) videos · ≈ \(saving)"
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    // MARK: Summary

    /// Shows a finished run's summary here, once the user is on this tab, replacing the queue sheet if it's up.
    private func showSummaryIfReady() {
        guard appState.selectedTab == .shrink, let summary = queue.summary else { return }
        switch route {
        case nil, .some(.queue):
            route = .summary(summary)
        default:
            break
        }
    }
}

#Preview {
    ShrinkTabView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
