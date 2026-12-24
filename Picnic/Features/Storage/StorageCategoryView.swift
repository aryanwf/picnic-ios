import SwiftUI

/// Every item in one storage category, largest first, as a thumbnail grid. Tapping a photo opens the swiper on
/// the category's items from that one onward. `accessory` is the category's action or note from the breakdown.
struct StorageCategoryView<Accessory: View>: View {
    let category: StorageCategory
    @ViewBuilder var accessory: Accessory

    @Environment(AppState.self) private var appState
    @State private var items: [StorageItem]?
    @State private var shown = 150

    private static var pageStep: Int { 150 }
    /// The swiper gets at most this many items from the tapped one.
    private static var deckLimit: Int { 300 }

    private var model: StorageBreakdownModel { StorageBreakdownModel.shared }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.md) {
                header
                accessory
                content
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
        .picnicBackground()
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.summary?.measuredAt) {
            let loaded = await model.items(in: category)
            if Task.isCancelled { return }
            items = loaded
        }
    }

    private var header: some View {
        let slice = model.summary?.slice(category)
        let bytes = slice?.bytes ?? 0
        let count = slice?.count ?? 0
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .center, spacing: Spacing.sm) {
                StorageCategoryBadge(category: category, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ByteFormatter.string(bytes))
                        .font(PicnicFont.display(40, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .foregroundStyle(PicnicColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(Self.countText(count))
                        .picnicLabel()
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(category.title): \(ByteFormatter.spoken(bytes)) across \(Self.countText(count))")

            Text(category.gridSizeNote)
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let items {
            if items.isEmpty {
                Text("Nothing here right now.")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: Radius.md)
            } else {
                StorageAssetGrid(
                    items: Array(items.prefix(shown)),
                    onSelect: category == .bursts ? nil : { index in open(items, at: index) }
                )
                if items.count > shown {
                    Button("Show \(min(Self.pageStep, items.count - shown)) more") {
                        shown += Self.pageStep
                    }
                    .buttonStyle(.picnicSecondary)
                }
                if category == .bursts {
                    Text("To trim a burst, open it in Photos, tap Select and keep the frames you like. Photos moves the rest to Recently Deleted.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            HStack(spacing: Spacing.xs) {
                ProgressView()
                    .tint(PicnicColor.lime)
                Text("Sorting by size…")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, Spacing.xl)
            .accessibilityElement(children: .combine)
        }
    }

    private func open(_ items: [StorageItem], at index: Int) {
        guard index >= 0, index < items.count else { return }
        let ids = items[index...].prefix(Self.deckLimit).map(\.id)
        appState.openDeck(.assets(kind: .custom, title: category.title, ref: "storage:\(category.rawValue)", assetIDs: Array(ids)))
    }

    private static func countText(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count.formatted()) items"
    }
}
