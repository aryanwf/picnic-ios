import SwiftData
import SwiftUI

/// Explore tab (spec 6.5): discovery entries (Smart Stacks, Search, Memory Map, People), the month grid
/// with "% sorted" rings grouped by year, albums and smart albums.
struct ExploreView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos

    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" }) private var decidedRecords: [AssetRecord]

    @State private var albums: [PhotoAlbum] = []
    @State private var covers: [String: String] = [:]
    @State private var smartAlbums: [ExploreSmartAlbum] = []
    @State private var collapsedYears: Set<Int> = []

    private var progress: MonthProgressModel { MonthProgressModel.shared }

    private var refreshKey: String {
        "\(photos.changeToken)|\(decidedRecords.count)|\(photos.authorization.canRead)"
    }

    private let monthColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                    if !photos.authorization.canRead {
                        PhotoAccessPrompt()
                    }
                    discoverSection
                    toolsSection
                    monthsSection
                    albumsSection
                    smartAlbumsSection
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.xxl)
            }
            .scrollIndicators(.hidden)
            .picnicBackground()
            .navigationTitle("Explore")
            .navigationDestination(isPresented: Bindable(appState).isEditedPhotosShown) {
                FlattenIntroView()
            }
            .task(id: refreshKey) {
                let decided = Set(decidedRecords.map(\.assetID))
                await progress.refresh(photos: photos, decided: decided)
            }
            .task(id: photos.changeToken) {
                guard photos.authorization.canRead else { return }
                let loaded = await photos.loadAlbums()
                albums = loaded.sorted { $0.assetCount > $1.assetCount }
                smartAlbums = await ExploreSmartAlbum.load()
                covers = await AlbumCovers.load(albumIDs: albums.prefix(12).map(\.id))
            }
        }
    }

    // MARK: Discover

    private var discoverSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Discover")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                NavigationLink { SmartStacksView() } label: {
                    DiscoverTile(title: "Smart Stacks", subtitle: "Blurry, duplicates, junk", systemImage: "sparkles.rectangle.stack", tint: PicnicColor.lime)
                }
                NavigationLink { SearchView() } label: {
                    DiscoverTile(title: "Search", subtitle: "Swipe by vibe", systemImage: "magnifyingglass", tint: PicnicColor.orchid)
                }
                NavigationLink { MemoryMapView() } label: {
                    DiscoverTile(title: "Memory Map", subtitle: "Swipe a trip", systemImage: "map", tint: PicnicColor.lavender)
                }
                NavigationLink { PeopleView() } label: {
                    DiscoverTile(title: "People", subtitle: "Who's in this?", systemImage: "person.2", tint: PicnicColor.pink)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Tools

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Tools")
            NavigationLink { FlattenIntroView() } label: {
                ToolRow(
                    title: "Edited photos",
                    subtitle: "Keep only edits. Originals go to the Archive first.",
                    systemImage: "wand.and.stars",
                    tint: PicnicColor.orchid
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("Explains how it works before anything is changed.")
        }
    }

    // MARK: Months

    @ViewBuilder
    private var monthsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader(title: "Months") {
                if progress.isLoading {
                    ProgressView().controlSize(.small)
                } else if progress.totalAssets > 0 {
                    Text("\(percent(Double(progress.totalSorted) / Double(max(1, progress.totalAssets))))% sorted")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }

            if progress.months.isEmpty {
                Text(progress.hasLoaded ? "No photos yet." : "Counting your months...")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
            }

            ForEach(progress.years) { year in
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Button {
                        Haptics.selection()
                        withPicnicAnimation(Motion.smooth) {
                            if collapsedYears.contains(year.year) {
                                collapsedYears.remove(year.year)
                            } else {
                                collapsedYears.insert(year.year)
                            }
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: String(year.year))
                                .font(PicnicFont.display(30))
                                .foregroundStyle(PicnicColor.textPrimary)
                            Text("\(year.total) items")
                                .font(PicnicFont.footnote)
                                .foregroundStyle(PicnicColor.textTertiary)
                            Spacer()
                            Text("\(percent(year.fraction))%")
                                .font(PicnicFont.number(15))
                                .foregroundStyle(year.fraction >= 1 ? PicnicColor.lime : PicnicColor.textSecondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(PicnicColor.textTertiary)
                                .rotationEffect(.degrees(collapsedYears.contains(year.year) ? -90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if !collapsedYears.contains(year.year) {
                        LazyVGrid(columns: monthColumns, spacing: 10) {
                            ForEach(year.months) { month in
                                Button {
                                    Haptics.impact(.light)
                                    appState.openDeck(.month(month.month))
                                } label: {
                                    MonthCell(progress: month)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    // MARK: Albums

    @ViewBuilder
    private var albumsSection: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader(title: "Albums") {
                    NavigationLink("See all") { AlbumsView() }
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.lime)
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Spacing.sm) {
                        ForEach(albums.prefix(12)) { album in
                            Button {
                                appState.openDeck(.album(id: album.id, title: album.title))
                            } label: {
                                AlbumTile(album: album, coverID: covers[album.id], width: 128)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder
    private var smartAlbumsSection: some View {
        if !smartAlbums.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Smart albums")
                VStack(spacing: 0) {
                    ForEach(Array(smartAlbums.enumerated()), id: \.element.id) { index, album in
                        Button {
                            appState.openDeck(.album(id: album.id, title: album.title))
                        } label: {
                            ExploreSmartAlbumRow(album: album)
                        }
                        .buttonStyle(.plain)
                        if index < smartAlbums.count - 1 {
                            Divider().overlay(PicnicColor.stroke)
                        }
                    }
                }
                .glassCard(padding: Spacing.sm)
            }
        }
    }

    private func percent(_ fraction: Double) -> Int {
        let value = fraction * 100
        // Never show 100% unless the month is truly done.
        if value > 99 && value < 100 { return 99 }
        return Int(value.rounded())
    }
}

/// One month in the grid: ring with "% sorted", month name and count.
private struct MonthCell: View {
    let progress: MonthProgress

    private var percent: Int {
        let value = progress.fraction * 100
        if value > 99 && value < 100 { return 99 }
        return Int(value.rounded())
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                ProgressRing(progress: progress.fraction, lineWidth: 4, tint: progress.isComplete ? PicnicColor.keep : PicnicColor.lime)
                if progress.isComplete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PicnicColor.keep)
                } else {
                    Text("\(percent)%")
                        .font(PicnicFont.number(13))
                        .foregroundStyle(PicnicColor.textPrimary)
                }
            }
            .frame(width: 52, height: 52)
            Text(progress.month.shortMonthName)
                .font(PicnicFont.display(20))
                .foregroundStyle(PicnicColor.textPrimary)
            Text("\(progress.total)")
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .glassBackground(cornerRadius: Radius.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(progress.month.title), \(percent) percent sorted, \(progress.total) items")
        .accessibilityAddTraits(.isButton)
    }
}

/// Entry tile for a discovery feature.
private struct DiscoverTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(PicnicFont.display(22))
                .foregroundStyle(PicnicColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Spacing.md)
        .contentShape(Rectangle())
    }
}

/// A full-width entry for a tool that opens its own explained flow.
private struct ToolRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PicnicFont.display(22))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(subtitle)
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PicnicColor.textTertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Spacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    ExploreView()
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
