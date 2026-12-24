import SwiftUI

/// "Where your space goes": the library split by resource type (Live Photo motion, videos, HEIC, JPEG and RAW
/// stills, edit originals, screenshots, burst extras, other), with counts, shares, iPhone vs iCloud, the biggest
/// months and the largest items. Rows open a size-sorted grid, and categories with a tool get a button for it.
///
/// Measuring runs in `StorageMeasurer` off the main thread and is cached on disk, so a return visit is instant
/// and only new or changed items are read again.
struct StorageView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var model: StorageBreakdownModel { StorageBreakdownModel.shared }

    private var refreshKey: String {
        "\(photos.changeToken)|\(photos.authorization.canRead)|\(photos.authorization == .limited)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if !photos.authorization.canRead {
                    PhotoAccessPrompt()
                } else {
                    if photos.authorization == .limited {
                        LimitedAccessBanner()
                    }
                    hero
                    if let summary = model.summary, summary.itemCount > 0 {
                        if summary.suggestsMostCompatible {
                            formatTip(summary)
                        }
                        categoriesSection(summary)
                        locationSection(summary)
                        if !summary.months.isEmpty {
                            monthsSection(summary)
                        }
                        if !summary.largest.isEmpty {
                            largestSection(summary)
                        }
                        methodNote(summary)
                    }
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
        .picnicBackground()
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: StorageCategory.self) { category in
            StorageCategoryView(category: category) {
                categoryAccessory(category)
            }
        }
        .task(id: refreshKey) {
            if model.summary != nil {
                // Library changes come in bursts (a save, then iCloud updates), so let them settle.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { return }
            }
            await model.refresh(photos: photos)
        }
        .refreshable {
            await model.refresh(photos: photos, force: true)
        }
    }

    // MARK: Hero

    private var hero: some View {
        let summary = model.summary
        return VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Where your space goes")
                    .font(PicnicFont.display(30, italic: true, relativeTo: .title2))
                    .foregroundStyle(PicnicColor.textSecondary)
                Text(summary.map { ByteFormatter.string($0.totalBytes) } ?? "—")
                    .font(PicnicFont.display(64, relativeTo: .largeTitle))
                    .tracking(-0.6)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .picnicAnimation(Motion.smooth, value: summary?.totalBytes)
                Text(heroSubline(summary))
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(heroAccessibilityLabel(summary))

            if let summary, summary.totalBytes > 0 {
                StorageBar(summary: summary)
            }

            statusLine(hasSummary: summary != nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func heroSubline(_ summary: StorageSummary?) -> String {
        guard let summary else { return "Measuring your library by type, without opening a single photo." }
        if summary.itemCount == 0 { return "No photos or videos yet." }
        if summary.totalBytes == 0 { return "iOS didn't report file sizes, so Picnic can't measure your library on this version." }
        let items = summary.itemCount == 1 ? "1 photo or video" : "\(summary.itemCount.formatted()) photos and videos"
        return "\(items) · measured \(summary.measuredAt.formatted(.relative(presentation: .named)))"
    }

    private func heroAccessibilityLabel(_ summary: StorageSummary?) -> String {
        guard let summary else { return "Where your space goes. Measuring your library." }
        return "Where your space goes: \(ByteFormatter.spoken(summary.totalBytes)). \(heroSubline(summary))"
    }

    @ViewBuilder
    private func statusLine(hasSummary: Bool) -> some View {
        if let progress = model.progress {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ProgressView(value: progress)
                    .tint(PicnicColor.lime)
                Text(model.statusText ?? "")
                    .font(PicnicFont.footnote)
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.textTertiary)
                if hasSummary {
                    Text("Showing the last measurement until this finishes.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textTertiary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.statusText ?? "Measuring")
            .accessibilityValue("\(Int((progress * 100).rounded(.down))) percent")
        } else if model.isWorking || !hasSummary {
            HStack(spacing: Spacing.xs) {
                ProgressView()
                    .controlSize(.small)
                    .tint(PicnicColor.lime)
                Text(model.statusText ?? "Measuring…")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Tip

    private func formatTip(_ summary: StorageSummary) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "lightbulb")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PicnicColor.lime)
                .frame(width: 36, height: 36)
                .background(Circle().fill(PicnicColor.lime.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Your camera may be set to Most Compatible. High Efficiency saves about half for new photos (Settings › Camera › Formats).")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Based on \(summary.recentCameraJPEG.formatted()) camera-style JPEGs from the last two years. Photos you already took stay as they are.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Categories

    private func categoriesSection(_ summary: StorageSummary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("By type")
            VStack(spacing: 0) {
                ForEach(Array(summary.slices.enumerated()), id: \.element.id) { index, slice in
                    if index > 0 {
                        Divider().overlay(PicnicColor.stroke).padding(.leading, 48)
                    }
                    categoryRow(slice, summary: summary)
                }
            }
            .glassCard(padding: Spacing.sm)
        }
    }

    private func categoryRow(_ slice: StorageSummary.Slice, summary: StorageSummary) -> some View {
        let category = slice.category
        let size = ByteFormatter.string(slice.bytes)
        let percent = summary.percentText(of: slice.bytes)
        let detail = rowDetail(slice, summary: summary)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.sm))
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            NavigationLink(value: category) {
                HStack(spacing: Spacing.sm) {
                    StorageCategoryBadge(category: category)
                    layout {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(category.title)
                                .font(PicnicFont.headline)
                                .foregroundStyle(PicnicColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(detail)
                                .font(PicnicFont.footnote)
                                .foregroundStyle(PicnicColor.textSecondary)
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !dynamicTypeSize.isAccessibilitySize {
                            Spacer(minLength: Spacing.xs)
                        }
                        VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                            Text(size)
                                .font(PicnicFont.ui(17, weight: .semibold, relativeTo: .headline))
                                .monospacedDigit()
                                .foregroundStyle(PicnicColor.textPrimary)
                                .lineLimit(1)
                            Text(percent)
                                .font(PicnicFont.footnote)
                                .monospacedDigit()
                                .foregroundStyle(category.color)
                                .lineLimit(1)
                        }
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PicnicColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(category.title), \(ByteFormatter.spoken(slice.bytes)), \(percent.replacingOccurrences(of: "< 1%", with: "under 1 percent").replacingOccurrences(of: "%", with: " percent")) of your library. \(detail)")
            .accessibilityHint("Shows these items, largest first.")
            .accessibilityAddTraits(.isButton)

            categoryAccessory(category)
                .padding(.leading, 48)
        }
    }

    private func rowDetail(_ slice: StorageSummary.Slice, summary: StorageSummary) -> String {
        let count = slice.count == 1 ? "1 item" : "\(slice.count.formatted()) items"
        switch slice.category {
        case .livePhotoMotion where slice.count > 0:
            return "\(count) · about \(ByteFormatter.string(slice.bytes / Int64(slice.count))) each"
        case .editOriginals where summary.renderBytes > 0:
            return "\(count) · their edited versions add \(ByteFormatter.string(summary.renderBytes)) under Photos"
        default:
            return count
        }
    }

    /// The category's tool, or a note when there isn't one yet.
    @ViewBuilder
    private func categoryAccessory(_ category: StorageCategory) -> some View {
        switch category {
        case .videos:
            actionButton("Shrink videos", systemImage: AppTab.shrinkSymbol, hint: "Opens the Shrink tab.") {
                appState.show(.shrink)
            }
        case .screenshots:
            actionButton("Review screenshots", systemImage: "rectangle.stack", hint: "Opens your screenshots in the swiper.") {
                appState.openDeck(.screenshots)
            }
        case .livePhotoMotion:
            actionButton("Shrink Live Photos", systemImage: "livephoto", hint: "Opens the Shrink tab, where Live Photos have their own section.") {
                appState.show(.shrink)
            }
        case .editOriginals:
            actionButton("Keep only edits", systemImage: "wand.and.stars", hint: "Opens Edited photos in Explore, which explains how it works before anything changes.") {
                appState.showEditedPhotos()
            }
        default:
            EmptyView()
        }
    }

    private func actionButton(_ title: String, systemImage: String, hint: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.picnicChip(selected: false))
        .accessibilityHint(hint)
        .padding(.bottom, Spacing.xs)
    }

    // MARK: iPhone vs iCloud

    private func locationSection(_ summary: StorageSummary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("On this iPhone")
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if summary.knowsLocation {
                    locationRow("On this iPhone", bytes: summary.localBytes, systemImage: "iphone", tint: PicnicColor.lime)
                    locationRow("Only in iCloud", bytes: summary.cloudBytes, systemImage: "icloud", tint: PicnicColor.lavender)
                    if summary.unknownLocationBytes > 0 {
                        locationRow("Unknown", bytes: summary.unknownLocationBytes, systemImage: "questionmark.circle", tint: PicnicColor.textTertiary)
                    }
                    Text("An estimate from per-file flags iOS doesn't document. With Optimize iPhone Storage, photos kept in iCloud still leave a small preview here.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    locationRow("Unknown", bytes: summary.totalBytes, systemImage: "questionmark.circle", tint: PicnicColor.textTertiary)
                    Text("iOS didn't say which files are on this iPhone and which are only in iCloud, so the sizes above are the full originals wherever they are.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
    }

    private func locationRow(_ title: String, bytes: Int64, systemImage: String, tint: Color) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title)
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textPrimary)
            Spacer(minLength: Spacing.xs)
            Text(ByteFormatter.string(bytes))
                .font(PicnicFont.ui(16, weight: .semibold, relativeTo: .callout))
                .monospacedDigit()
                .foregroundStyle(PicnicColor.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): about \(ByteFormatter.spoken(bytes))")
    }

    // MARK: Months

    private func monthsSection(_ summary: StorageSummary) -> some View {
        let peak = max(1, summary.months.map(\.bytes).max() ?? 1)
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Biggest months")
            VStack(spacing: 0) {
                ForEach(Array(summary.months.enumerated()), id: \.element.id) { index, month in
                    if index > 0 {
                        Divider().overlay(PicnicColor.stroke)
                    }
                    Button {
                        Haptics.selection()
                        appState.openDeck(.month(month.month))
                    } label: {
                        monthRow(month, peak: peak)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(month.month.title): \(ByteFormatter.spoken(month.bytes)), \(month.count) items")
                    .accessibilityHint("Opens this month in the swiper.")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .glassCard(padding: Spacing.sm)
        }
    }

    private func monthRow(_ month: StorageSummary.Month, peak: Int64) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.month.title)
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Spacer(minLength: Spacing.xs)
                Text(ByteFormatter.string(month.bytes))
                    .font(PicnicFont.ui(16, weight: .semibold, relativeTo: .callout))
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.textPrimary)
            }
            GeometryReader { proxy in
                Capsule(style: .continuous)
                    .fill(PicnicColor.lavender.opacity(0.8))
                    .frame(width: max(4, proxy.size.width * CGFloat(Double(month.bytes) / Double(peak))))
            }
            .frame(height: 6)
            Text(month.count == 1 ? "1 item · Review" : "\(month.count.formatted()) items · Review")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
    }

    // MARK: Largest items

    private func largestSection(_ summary: StorageSummary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Largest items")
            StorageAssetGrid(items: summary.largest, minimumCell: 76) { index in
                let ids = summary.largest.dropFirst(index).map(\.id)
                appState.openDeck(.assets(kind: .custom, title: "Largest items", ref: "storage:largest", assetIDs: ids))
            }
            Text("Whole items, every part included: what deleting one would free.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: How it's measured

    private func methodNote(_ summary: StorageSummary) -> some View {
        var lines = [
            "Sizes come from each file's metadata, so no photo is opened or downloaded. Every part is counted once: a Live Photo's still is under Photos and its motion under Live Photo motion.",
            "They're the full-size files Photos keeps. Settings › General › iPhone Storage counts differently (previews, caches and Recently Deleted), so the totals won't match exactly.",
            "Hidden items and Recently Deleted aren't included.",
        ]
        if summary.missingSizeCount > 0 {
            lines.append("\(summary.missingSizeCount.formatted()) items didn't report every size, so they count as smaller than they are.")
        }
        if summary.isLimited {
            lines.append("Picnic can only see the photos you picked, so only those are measured.")
        }
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("How this is measured")
                .picnicLabel()
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        StorageView()
    }
    .environment(AppState())
    .environment(PhotoLibraryService())
    .preferredColorScheme(.dark)
}
