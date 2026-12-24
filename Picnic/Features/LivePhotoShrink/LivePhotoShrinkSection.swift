import SwiftData
import SwiftUI

/// The "Live Photos" section of the Shrink tab: what dropping or compressing the motion would free, the biggest
/// few, and "Shrink all" with one mode. Tapping a photo opens `LivePhotoShrinkDetailView` to preview both modes.
struct LivePhotoShrinkSection: View {
    @Binding var mode: LivePhotoShrinkMode
    var isLimited: Bool
    var onShrinkAll: (LivePhotoBatchRequest) -> Void

    private var library: LivePhotoLibraryModel { LivePhotoLibraryModel.shared }
    private var queue: ShrinkQueue { ShrinkQueue.shared }

    var body: some View {
        if library.hasLoaded && library.total == 0 {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader(title: "Live Photos") {
                    if library.hasLoaded && !library.items.isEmpty {
                        NavigationLink(value: LivePhotoListRoute(mode: mode)) {
                            Text("See all \(library.items.count)")
                                .font(PicnicFont.subheadline)
                                .foregroundStyle(PicnicColor.lime)
                                .monospacedDigit()
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                content
            }
            .padding(.bottom, Spacing.md)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !library.hasLoaded && library.items.isEmpty {
            HStack(spacing: Spacing.xs) {
                ProgressView()
                    .controlSize(.small)
                    .tint(PicnicColor.lime)
                Text(library.total > 0 ? "Measuring \(library.measured) of \(library.total) Live Photos" : "Finding your Live Photos")
                    .monospacedDigit()
            }
            .font(PicnicFont.footnote)
            .foregroundStyle(PicnicColor.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: Radius.md, padding: Spacing.md)
        } else if library.items.isEmpty {
            Text(library.doneCount > 0
                 ? "Every Live Photo worth shrinking already has a smaller copy."
                 : "Your Live Photos are already small.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: Radius.md)
        } else {
            summaryCard
            ForEach(library.sorted(by: mode).prefix(LivePhotoLibraryModel.previewLimit)) { item in
                NavigationLink(value: item) {
                    LivePhotoRow(item: item, mode: mode, state: queue.state(for: item.id))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var summaryCard: some View {
        let batch = library.sorted(by: mode).filter { !queue.contains($0.id) }
        let saving = batch.reduce(Int64(0)) { $0 + $1.saving(mode) }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                BigNumberHeader(
                    value: "≈ " + ByteFormatter.string(library.totalSaving(mode)),
                    label: mode == .stillOnly ? "Freed by dropping the motion" : "Freed by compressing",
                    size: 34,
                    accent: PicnicColor.lime
                )
                Spacer(minLength: 0)
            }
            Text("Each Live Photo keeps a short video next to the photo. Pick what to keep:")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LivePhotoModeChips(mode: $mode)
            if batch.count > 0 {
                Button {
                    onShrinkAll(LivePhotoBatchRequest(items: batch, mode: mode))
                } label: {
                    Label(
                        "Shrink all \(batch.count) · ≈ \(ByteFormatter.string(saving))",
                        systemImage: "square.stack.3d.down.right"
                    )
                    .monospacedDigit()
                }
                .buttonStyle(.picnicSecondary)
                .accessibilityLabel("Shrink all \(batch.count) Live Photos, saves about \(ByteFormatter.spoken(saving))")
            }
            ShrinkPreservedNote()
            LivePhotoCaveatNote()
            if isLimited {
                Text("Picnic can only see the photos you picked.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .glassCard()
    }
}

/// Every Live Photo worth shrinking, biggest saving first, with "Shrink all" for one mode.
struct LivePhotoListView: View {
    @State private var mode: LivePhotoShrinkMode
    @State private var pageSize = LivePhotoListView.pageStep
    @State private var batch: LivePhotoBatchRequest?
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(AppState.self) private var appState

    private static let pageStep = 50

    private var library: LivePhotoLibraryModel { LivePhotoLibraryModel.shared }
    private var queue: ShrinkQueue { ShrinkQueue.shared }

    init(mode: LivePhotoShrinkMode) {
        _mode = State(initialValue: mode)
    }

    var body: some View {
        let list = library.sorted(by: mode)
        let pending = list.filter { !queue.contains($0.id) }
        let saving = pending.reduce(Int64(0)) { $0 + $1.saving(mode) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    BigNumberHeader(value: "≈ " + ByteFormatter.string(saving), label: "\(pending.count) to shrink", size: 40, accent: PicnicColor.lime)
                    LivePhotoModeChips(mode: $mode)
                    ShrinkPreservedNote()
                    LivePhotoCaveatNote()
                }
                .padding(.bottom, Spacing.sm)

                if list.isEmpty {
                    Text("No Live Photos left to shrink.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard(cornerRadius: Radius.md)
                }
                ForEach(list.prefix(pageSize)) { item in
                    NavigationLink(value: item) {
                        LivePhotoRow(item: item, mode: mode, state: queue.state(for: item.id))
                    }
                    .buttonStyle(.plain)
                }
                if list.count > pageSize {
                    Button("Show \(min(Self.pageStep, list.count - pageSize)) more") {
                        pageSize += Self.pageStep
                    }
                    .buttonStyle(.picnicSecondary)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
        .picnicBackground()
        .navigationTitle("Live Photos")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { _, _ in pageSize = Self.pageStep }
        .safeAreaInset(edge: .bottom) {
            if !pending.isEmpty {
                Button {
                    batch = LivePhotoBatchRequest(items: pending, mode: mode)
                } label: {
                    Label("Shrink all \(pending.count) · ≈ \(ByteFormatter.string(saving))", systemImage: AppTab.shrinkSymbol)
                        .monospacedDigit()
                }
                .buttonStyle(.picnicPrimary)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.sm)
                .background(.ultraThinMaterial)
            }
        }
        .sheet(item: $batch) { request in
            LivePhotoBatchSheet(request: request)
                .environment(photos)
                .environment(appState)
        }
    }
}
