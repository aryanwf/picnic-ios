import Photos
import SwiftData
import SwiftUI

/// The Shrink tab: the biggest space wins in the library, as a first-class feature rather than a tool row.
/// Tapping a video opens `VideoShrinkDetailView` for custom quality and trim.
struct ShrinkTabView: View {
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    /// Shrink copies, for the "Freed by shrinking" total.
    @Query(filter: #Predicate<AssetRecord> { $0.shrunkFromAssetID != nil }) private var shrunkCopies: [AssetRecord]

    @State private var pageSize = ShrinkTabView.pageStep
    @State private var sort: ShrinkSort = .savings
    @State private var filter: ShrinkFilter = .all

    private static let pageStep = 40

    private var library: ShrinkLibraryModel { ShrinkLibraryModel.shared }

    var body: some View {
        NavigationStack {
            content
                .picnicBackground()
                .navigationTitle("Shrink")
                .navigationDestination(for: ShrinkVideoItem.self) { item in
                    VideoShrinkDetailView(item: item)
                }
        }
    }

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
        } else if library.hasLoaded && library.total == 0 {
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
            LazyVStack(alignment: .leading, spacing: Spacing.lg) {
                if photos.authorization == .limited {
                    LimitedAccessBanner()
                }

                ShrinkHeroHeader(
                    potentialSavings: library.potentialSavings,
                    videoCount: library.savingCount,
                    libraryVideoBytes: library.libraryVideoBytes,
                    freedSoFar: shrunkCopies.shrinkSavedTotal,
                    measuring: library.hasLoaded ? nil : (done: library.measured, total: library.total)
                )

                if library.isAllTidy {
                    ShrinkAllTidyCard(hiddenCount: library.hiddenCopyCount + library.shrunkOriginalCount)
                }

                allVideosSection
                hiddenFootnote
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
        .onChange(of: sort) { _, _ in pageSize = Self.pageStep }
        .onChange(of: filter) { _, _ in pageSize = Self.pageStep }
        .refreshable {
            await library.refresh(photos: photos, context: modelContext, force: true)
        }
    }

    // MARK: All videos

    private var allVideosSection: some View {
        let list = library.list(sort: sort, filter: filter)
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader(title: "All videos") { sortMenu }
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
            LazyVStack(spacing: Spacing.sm) {
                ForEach(list.prefix(pageSize)) { item in
                    NavigationLink(value: item) {
                        ShrinkVideoRow(item: item, traits: library.traits[item.id])
                    }
                    .buttonStyle(.plain)
                }
            }
            if list.count > pageSize {
                Button("Show \(min(Self.pageStep, list.count - pageSize)) more") {
                    pageSize += Self.pageStep
                }
                .buttonStyle(.picnicSecondary)
            }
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
