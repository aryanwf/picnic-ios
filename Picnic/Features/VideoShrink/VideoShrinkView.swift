import Observation
import Photos
import SwiftData
import SwiftUI

/// Measures every video in the library and keeps them sorted by size, largest first.
@MainActor
@Observable
final class VideoListModel {
    private(set) var items: [ShrinkVideoItem] = []
    private(set) var measured = 0
    private(set) var total = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    /// Copies made by Video Shrink, left out of the list so nothing gets shrunk twice.
    private(set) var hiddenCopyCount = 0

    var totalBytes: Int64 { items.reduce(Int64(0)) { $0 + $1.bytes } }

    var potentialSavings: Int64 {
        items.reduce(Int64(0)) { sum, item in
            sum + max(0, item.bytes - ShrinkPreset.hevc1080.estimatedBytes(for: item, seconds: item.duration))
        }
    }

    /// `shrunkCopyIDs` are the copies the store knows about; copies are also recognized by their file name.
    func load(_ photos: PhotoLibraryService, shrunkCopyIDs: Set<String>, force: Bool = false) async {
        guard photos.authorization.canRead, !isLoading, force || !hasLoaded else { return }
        isLoading = true
        defer {
            isLoading = false
            hasLoaded = true
        }

        let fetch = photos.fetchAllAssets(mediaTypes: [.video], ascending: false)
        total = fetch.count
        measured = 0
        hiddenCopyCount = 0
        var collected: [ShrinkVideoItem] = []
        collected.reserveCapacity(fetch.count)
        var index = 0
        while index < fetch.count {
            if Task.isCancelled { return }
            let end = min(index + 40, fetch.count)
            let batch = fetch.objects(at: IndexSet(integersIn: index..<end))
            let measuredBatch: [ShrinkVideoItem] = await Task.detached(priority: .userInitiated) {
                batch.map { ShrinkVideoItem(asset: $0) }
            }.value
            let originals = measuredBatch.filter { !$0.hasShrinkFilename && !shrunkCopyIDs.contains($0.id) }
            hiddenCopyCount += measuredBatch.count - originals.count
            collected.append(contentsOf: originals)
            index = end
            measured = end
            items = collected.sorted { $0.bytes > $1.bytes }
        }
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }
}

/// Video trim & shrink (spec N8): the biggest videos first, each with an estimated saving.
struct VideoShrinkView: View {
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @State private var model = VideoListModel()

    var body: some View {
        Group {
            if !photos.authorization.canRead {
                FeaturePlaceholder(title: "No photo access", systemImage: "lock", message: "Allow photo access in Settings to find your biggest videos.")
            } else if model.hasLoaded && model.items.isEmpty && model.hiddenCopyCount > 0 {
                FeaturePlaceholder(title: "All shrunk", systemImage: "checkmark.circle", message: "Your only videos are copies Picnic already shrank.")
            } else if model.hasLoaded && model.items.isEmpty {
                FeaturePlaceholder(title: "No videos", systemImage: "film", message: "There are no videos in your library.")
            } else {
                list
            }
        }
        .picnicBackground()
        .navigationTitle("Shrink Videos")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(photos, shrunkCopyIDs: modelContext.shrunkCopyIDs()) }
        .refreshable { await model.load(photos, shrunkCopyIDs: modelContext.shrunkCopyIDs(), force: true) }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .bottom, spacing: Spacing.lg) {
                    BigNumberHeader(value: ByteFormatter.string(model.totalBytes), label: "In videos", size: 40)
                    BigNumberHeader(value: "≈ " + ByteFormatter.string(model.potentialSavings), label: "Could save", size: 40, accent: PicnicColor.lime)
                }
                .padding(.bottom, Spacing.xs)

                if model.isLoading {
                    HStack(spacing: Spacing.xs) {
                        ProgressView().tint(PicnicColor.lime)
                        Text("Measuring \(model.measured) of \(model.total) videos…")
                            .font(PicnicFont.footnote)
                            .monospacedDigit()
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }

                if model.hiddenCopyCount > 0 {
                    Label(
                        model.hiddenCopyCount == 1 ? "1 already-shrunk copy hidden" : "\(model.hiddenCopyCount) already-shrunk copies hidden",
                        systemImage: "arrow.down.right.and.arrow.up.left"
                    )
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
                }

                ForEach(model.items) { item in
                    NavigationLink {
                        VideoShrinkDetailView(item: item) { model.remove(item.id) }
                    } label: {
                        VideoRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
    }
}

private struct VideoRow: View {
    let item: ShrinkVideoItem

    var body: some View {
        let saving = max(0, item.bytes - ShrinkPreset.hevc1080.estimatedBytes(for: item, seconds: item.duration))
        HStack(spacing: Spacing.md) {
            CreativeThumbnail(assetID: item.id, cornerRadius: 10, pointSize: 72)
                .frame(width: 64, height: 64)
                .overlay(alignment: .bottomTrailing) {
                    Text(item.durationText)
                        .font(PicnicFont.ui(10, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(4)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(ByteFormatter.string(item.bytes))
                    .font(PicnicFont.display(24, relativeTo: .title3))
                    .foregroundStyle(PicnicColor.textPrimary)
                HStack(spacing: 6) {
                    Text(item.resolutionLabel)
                    if let date = item.date {
                        Text("·")
                        Text(date, format: .dateTime.day().month(.abbreviated).year())
                    }
                }
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer(minLength: 0)
            if saving > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("≈ " + ByteFormatter.string(saving))
                        .font(PicnicFont.ui(15, weight: .semibold))
                        .foregroundStyle(PicnicColor.lime)
                    Text("to save")
                        .picnicLabel()
                }
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { VideoShrinkView() }
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
