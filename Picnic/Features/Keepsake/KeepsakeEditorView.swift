import Photos
import SwiftData
import SwiftUI
import UIKit

/// Keepsake cards (spec N6): pick a template and photos, add a caption, then share or save the card.
/// With no `assetIDs`, it offers your favorites and kept photos (newest first).
struct KeepsakeEditorView: View {
    private let initialAssetIDs: [String]

    init(assetIDs: [String] = []) {
        self.initialAssetIDs = assetIDs
    }

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @State private var candidates: [String] = []
    @State private var selection: [String] = []
    @State private var originals: [String: UIImage] = [:]
    @State private var filtered: [String: UIImage] = [:]
    @State private var template: KeepsakeTemplate = .polaroid
    @State private var caption = ""
    @State private var captionEdited = false
    @State private var filmLook = true
    @State private var rendered: UIImage?
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var status: String?

    private static let maxSelection = 9

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                preview
                templatePicker
                captionField
                Toggle(isOn: $filmLook) {
                    Label("Instant film look", systemImage: "camera.filters")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textPrimary)
                }
                .tint(PicnicColor.lime)
                .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
                photoPicker
                actions
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .picnicBackground()
        .navigationTitle("Keepsake")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCandidates() }
        .task(id: selection) {
            await loadImages()
            refreshDefaultCaption()
            render()
        }
        .onChange(of: template) { _, newTemplate in
            fillSelection(for: newTemplate)
            refreshDefaultCaption()
            render()
        }
        .onChange(of: caption) { _, _ in render() }
        .onChange(of: filmLook) { _, _ in
            filtered = [:]
            render()
        }
    }

    // MARK: Sections

    private var preview: some View {
        ZStack {
            if let rendered {
                Image(uiImage: rendered)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 12)
                    .accessibilityLabel("Keepsake preview")
            } else if isLoading {
                ProgressView().tint(PicnicColor.lime)
            } else if candidates.isEmpty {
                FeaturePlaceholder(title: "Nothing to keep yet", systemImage: "heart", message: "Keep or favorite a few photos while you swipe, then come back to make a card.")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 440)
    }

    private var templatePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(KeepsakeTemplate.allCases) { item in
                    Button {
                        Haptics.selection()
                        withPicnicAnimation { template = item }
                    } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                    .buttonStyle(.picnicChip(selected: item == template))
                }
            }
        }
    }

    private var captionField: some View {
        let binding = Binding<String>(
            get: { caption },
            set: { newValue in
                caption = newValue
                captionEdited = true
            }
        )
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(template == .yearInPhotos ? "Title" : "Caption")
                .picnicLabel()
            TextField("Write something", text: binding)
                .font(PicnicFont.body)
                .foregroundStyle(PicnicColor.textPrimary)
                .submitLabel(.done)
                .padding(Spacing.sm)
                .glassBackground(cornerRadius: Radius.sm)
        }
    }

    private var photoPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text("Photos").picnicLabel()
                Spacer()
                Text("\(min(selection.count, template.photoCount)) of \(template.photoCount)")
                    .font(PicnicFont.caption)
                    .monospacedDigit()
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.xs) {
                    ForEach(candidates, id: \.self) { id in
                        Button {
                            toggle(id)
                        } label: {
                            CreativeThumbnail(assetID: id, cornerRadius: 10, pointSize: 72)
                                .frame(width: 72, height: 72)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isUsed(id) ? PicnicColor.lime : Color.clear, lineWidth: 3)
                                }
                                .overlay(alignment: .topTrailing) {
                                    if let index = selection.firstIndex(of: id) {
                                        Text("\(index + 1)")
                                            .font(PicnicFont.ui(11, weight: .bold))
                                            .foregroundStyle(index < template.photoCount ? PicnicColor.onLime : PicnicColor.textPrimary)
                                            .frame(width: 20, height: 20)
                                            .background(Circle().fill(index < template.photoCount ? PicnicColor.lime : PicnicColor.surface))
                                            .padding(4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(selection.contains(id) ? "Selected photo" : "Photo")
                    }
                }
                .frame(height: 76)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let rendered {
            let image = Image(uiImage: rendered)
            VStack(spacing: Spacing.sm) {
                ShareLink(item: image, preview: SharePreview(caption.isEmpty ? "Keepsake" : caption, image: image)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.picnicPrimary)

                Button {
                    Task { await save(rendered) }
                } label: {
                    if isSaving {
                        ProgressView()
                    } else {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.picnicSecondary)
                .disabled(isSaving)

                if let status {
                    Text(status)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: Logic

    private func isUsed(_ id: String) -> Bool {
        guard let index = selection.firstIndex(of: id) else { return false }
        return index < template.photoCount
    }

    private func toggle(_ id: String) {
        Haptics.selection()
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else if selection.count < Self.maxSelection {
            selection.append(id)
        } else {
            selection.removeLast()
            selection.append(id)
        }
    }

    private func fillSelection(for template: KeepsakeTemplate) {
        guard selection.count < template.photoCount else { return }
        for id in candidates where !selection.contains(id) {
            selection.append(id)
            if selection.count >= template.photoCount { break }
        }
    }

    private func loadCandidates() async {
        guard candidates.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        var ids: [String]
        if !initialAssetIDs.isEmpty {
            ids = initialAssetIDs
        } else {
            let kept = Decision.kept.rawValue
            var descriptor = FetchDescriptor<AssetRecord>(
                predicate: #Predicate<AssetRecord> { $0.isFavorite || $0.decisionRaw == kept },
                sortBy: [SortDescriptor(\.decidedAt, order: .reverse)]
            )
            descriptor.fetchLimit = 120
            let records = (try? modelContext.fetch(descriptor)) ?? []
            let favorites = records.filter { $0.isFavorite }.map(\.assetID)
            let others = records.filter { !$0.isFavorite }.map(\.assetID)
            ids = favorites + others
        }

        var assets = photos.fetchAssets(withIDs: ids).filter { $0.mediaType != .video }
        if assets.isEmpty && initialAssetIDs.isEmpty {
            assets = Array(photos.fetchSmartAlbum(.smartAlbumFavorites, mediaTypes: [.image]).prefix(60))
        }
        if assets.isEmpty && initialAssetIDs.isEmpty {
            let recent = photos.fetchAllAssets(mediaTypes: [.image], ascending: false)
            assets = (0..<min(60, recent.count)).map { recent.object(at: $0) }
        }

        candidates = Array(assets.prefix(80).map(\.localIdentifier))
        selection = Array(candidates.prefix(template.photoCount))
    }

    private func loadImages() async {
        for id in selection where originals[id] == nil {
            if let image = await photos.image(forAssetID: id, targetSize: CGSize(width: 1200, height: 1200)) {
                originals[id] = image
            }
        }
    }

    private func displayImage(_ id: String) -> UIImage? {
        guard let original = originals[id] else { return nil }
        guard filmLook else { return original }
        if let cached = filtered[id] { return cached }
        let image = KeepsakeRenderer.filmLook(original)
        filtered[id] = image
        return image
    }

    private func refreshDefaultCaption() {
        guard !captionEdited else { return }
        caption = defaultCaption()
    }

    private var usedDates: [Date] {
        selection.prefix(template.photoCount).compactMap { photos.asset(withID: $0)?.creationDate }.sorted()
    }

    private func defaultCaption() -> String {
        let dates = usedDates
        switch template {
        case .polaroid:
            guard let date = dates.first else { return "Good times" }
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM ''yy"
            return formatter.string(from: date)
        case .collage:
            return "Moments worth keeping"
        case .filmStrip:
            return "Roll 01"
        case .yearInPhotos:
            let calendar = Calendar.current
            var counts: [Int: Int] = [:]
            for date in dates { counts[calendar.component(.year, from: date), default: 0] += 1 }
            let year = counts.max(by: { $0.value < $1.value })?.key ?? calendar.component(.year, from: Date())
            return String(year)
        }
    }

    private func subtitle() -> String {
        let dates = usedDates
        if template == .yearInPhotos {
            return "\(min(selection.count, template.photoCount)) moments worth keeping"
        }
        guard let first = dates.first, let last = dates.last else { return "" }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        let a = formatter.string(from: first)
        let b = formatter.string(from: last)
        return a == b ? a : "\(a) – \(b)"
    }

    private func render() {
        guard !selection.isEmpty else {
            rendered = nil
            return
        }
        let images = selection.prefix(template.photoCount).compactMap { displayImage($0) }
        let content = KeepsakeContent(images: images, caption: caption, subtitle: subtitle())
        rendered = KeepsakeRenderer.render(template: template, content: content)
        status = nil
    }

    private func save(_ image: UIImage) async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await KeepsakeRenderer.saveToPhotos(image)
            Haptics.success()
            status = "Saved to Photos"
        } catch {
            Haptics.error()
            status = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

#Preview {
    NavigationStack { KeepsakeEditorView() }
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
