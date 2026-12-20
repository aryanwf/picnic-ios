import AVFoundation
import AVKit
import Combine
import Observation
import Photos
import SwiftData
import SwiftUI

/// Rendering state for a Rewind reel.
@MainActor
@Observable
final class RewindModel {
    private(set) var progress: Double = 0
    private(set) var isRendering = false
    private(set) var videoURL: URL?
    private(set) var player: AVPlayer?
    var errorMessage: String?

    @ObservationIgnored private var work: Task<URL, Error>?

    static let maxPhotos = 20

    func generate(assetIDs ids: [String], options: RewindOptions, photos: PhotoLibraryService) {
        cancel()
        discardVideo()
        errorMessage = nil
        progress = 0
        isRendering = true

        let loader: RewindComposer.ImageLoader = { index in
            guard ids.indices.contains(index), let asset = photos.asset(withID: ids[index]) else { return nil }
            let image = await photos.image(for: asset, targetSize: CGSize(width: 1296, height: 2304), contentMode: .aspectFill)
            return RewindComposer.uprightCGImage(image)
        }
        let progressHandler: RewindComposer.ProgressHandler = { value in
            Task { @MainActor in self.updateProgress(value) }
        }
        let count = ids.count
        let task = Task.detached(priority: .userInitiated) { () throws -> URL in
            try await RewindComposer.compose(photoCount: count, options: options, loadImage: loader, progress: progressHandler)
        }
        work = task

        Task { [weak self] in
            do {
                let url = try await task.value
                self?.finish(url)
            } catch is CancellationError {
                self?.isRendering = false
            } catch {
                self?.isRendering = false
                self?.errorMessage = error.localizedDescription
                Haptics.error()
            }
        }
    }

    private func updateProgress(_ value: Double) {
        guard isRendering else { return }
        progress = value
    }

    private func finish(_ url: URL) {
        isRendering = false
        progress = 1
        videoURL = url
        let player = AVPlayer(url: url)
        player.isMuted = true
        self.player = player
        player.play()
        Haptics.success()
    }

    func cancel() {
        work?.cancel()
        work = nil
        isRendering = false
    }

    func discardVideo() {
        player?.pause()
        player = nil
        if let videoURL {
            try? FileManager.default.removeItem(at: videoURL)
        }
        videoURL = nil
    }

    func loop(_ item: AVPlayerItem?) {
        guard let player, let item, item === player.currentItem else { return }
        player.seek(to: .zero)
        player.play()
    }

    static func saveToPhotos(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}

/// Rewind reels (spec N10): a short 9:16 slideshow of your keepers with Ken Burns pans and a serif title card.
/// Pass a deck or asset IDs (a trip, a finished session) or let it use the photos you kept this month.
struct RewindPlayerView: View {
    enum Source: String, Identifiable {
        case given, keptThisMonth, favorites
        var id: String { rawValue }
    }

    private let givenSource: DeckSource?
    private let givenAssetIDs: [String]
    private let givenTitle: String?

    init(source: DeckSource? = nil, assetIDs: [String] = [], title: String? = nil) {
        self.givenSource = source
        self.givenAssetIDs = assetIDs
        self.givenTitle = title ?? source?.title
        _source = State(initialValue: (source != nil || !assetIDs.isEmpty) ? .given : .keptThisMonth)
    }

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @State private var model = RewindModel()
    @State private var source: Source
    @State private var assetIDs: [String] = []
    @State private var note: String?
    @State private var isLoadingPhotos = true
    @State private var showTitleCard = true
    @State private var titleText = ""
    @State private var saveStatus: String?
    @State private var isSaving = false

    private var hasGivenSource: Bool { givenSource != nil || !givenAssetIDs.isEmpty }

    private var sources: [Source] {
        hasGivenSource ? [.given, .keptThisMonth, .favorites] : [.keptThisMonth, .favorites]
    }

    private func sourceTitle(_ source: Source) -> String {
        switch source {
        case .given: return givenTitle ?? "This deck"
        case .keptThisMonth: return "This month"
        case .favorites: return "Favorites"
        }
    }

    private var options: RewindOptions {
        var options = RewindOptions()
        if showTitleCard {
            let trimmed = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            options.title = trimmed.isEmpty ? defaultTitle : trimmed
            options.subtitle = assetIDs.count == 1 ? "1 moment" : "\(assetIDs.count) moments"
        }
        return options
    }

    private var defaultTitle: String {
        switch source {
        case .given: return givenTitle ?? "Rewind"
        case .keptThisMonth: return YearMonth(date: Date()).title
        case .favorites: return "Favorites"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                stage
                    .frame(maxWidth: .infinity)

                if sources.count > 1 {
                    Picker("Photos", selection: $source) {
                        ForEach(sources) { item in
                            Text(sourceTitle(item)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.isRendering)
                }

                summary

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Toggle(isOn: $showTitleCard) {
                        Label("Title card", systemImage: "textformat")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textPrimary)
                    }
                    .tint(PicnicColor.lime)
                    if showTitleCard {
                        TextField(defaultTitle, text: $titleText)
                            .font(PicnicFont.display(22, italic: true))
                            .foregroundStyle(PicnicColor.textPrimary)
                            .submitLabel(.done)
                            .padding(Spacing.sm)
                            .glassBackground(cornerRadius: Radius.sm)
                    }
                }
                .glassCard(cornerRadius: Radius.md, padding: Spacing.md)
                .disabled(model.isRendering)

                actions
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .picnicBackground()
        .navigationTitle("Rewind")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: source) { await loadPhotos() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { notification in
            model.loop(notification.object as? AVPlayerItem)
        }
        .onDisappear {
            model.cancel()
            model.player?.pause()
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var stage: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        ZStack {
            if let player = model.player {
                VideoPlayer(player: player)
            } else {
                mosaic
                if model.isRendering {
                    Color.black.opacity(0.55)
                    VStack(spacing: Spacing.sm) {
                        ProgressRing(progress: model.progress, lineWidth: 5)
                            .frame(width: 64, height: 64)
                        Text("\(Int((model.progress * 100).rounded()))%")
                            .font(PicnicFont.number(17))
                            .foregroundStyle(PicnicColor.textPrimary)
                            .contentTransition(.numericText())
                        Text("Rolling the film…")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
            }
        }
        .frame(width: 270, height: 480)
        .background(PicnicColor.surface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(PicnicColor.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
    }

    private var mosaic: some View {
        let ids = Array(assetIDs.prefix(6))
        return ZStack {
            if ids.isEmpty {
                VStack(spacing: Spacing.sm) {
                    if isLoadingPhotos {
                        ProgressView().tint(PicnicColor.lime)
                    } else {
                        Image(systemName: "play.rectangle.on.rectangle")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(PicnicColor.lime)
                        Text("No photos here yet")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
            } else {
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: 3) {
                            ForEach(0..<2, id: \.self) { column in
                                let index = row * 2 + column
                                if index < ids.count {
                                    CreativeThumbnail(assetID: ids[index], cornerRadius: 0, pointSize: 140)
                                } else {
                                    Rectangle().fill(PicnicColor.surface)
                                }
                            }
                        }
                    }
                }
                .opacity(0.85)
                VStack {
                    Spacer()
                    Text(showTitleCard ? (titleText.isEmpty ? defaultTitle : titleText) : " ")
                        .font(PicnicFont.display(30, italic: true))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                        .padding(Spacing.md)
                }
            }
        }
    }

    private var summary: some View {
        let seconds = Int(options.estimatedDuration(photoCount: assetIDs.count).rounded())
        return VStack(alignment: .leading, spacing: 4) {
            Text(assetIDs.isEmpty ? "No photos" : "\(assetIDs.count) photos · \(seconds) s")
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.textPrimary)
            if let note {
                Text(note)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            if model.isRendering {
                Button(role: .cancel) {
                    model.cancel()
                } label: {
                    Label("Cancel", systemImage: "xmark")
                }
                .buttonStyle(.picnicSecondary)
            } else {
                Button {
                    saveStatus = nil
                    Haptics.impact(.medium)
                    model.generate(assetIDs: assetIDs, options: options, photos: photos)
                } label: {
                    Label(model.videoURL == nil ? "Make my Rewind" : "Make it again", systemImage: "sparkles")
                }
                .buttonStyle(.picnicPrimary)
                .disabled(assetIDs.isEmpty)
            }

            if let url = model.videoURL, !model.isRendering {
                AdaptiveButtonRow(alignment: .center) {
                    ShareLink(item: url, preview: SharePreview(defaultTitle)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.picnicSecondary)
                    Button {
                        Task { await save(url) }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Label("Save", systemImage: "square.and.arrow.down")
                        }
                    }
                    .buttonStyle(.picnicSecondary)
                    .disabled(isSaving)
                }
            }

            if let message = model.errorMessage ?? saveStatus {
                Text(message)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(model.errorMessage == nil ? PicnicColor.textSecondary : PicnicColor.archive)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: Data

    private func loadPhotos() async {
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        model.cancel()
        model.discardVideo()
        note = nil

        var assets: [PHAsset] = []
        switch source {
        case .given:
            if !givenAssetIDs.isEmpty {
                assets = photos.fetchAssets(withIDs: givenAssetIDs)
            } else if let givenSource {
                assets = await photos.loadAssets(for: givenSource)
            }
            assets = assets.filter { $0.mediaType == .image }
            let keptIDs = Set(modelContext.assetRecords(withDecision: .kept).map(\.assetID))
            let kept = assets.filter { keptIDs.contains($0.localIdentifier) }
            if kept.count >= 3 {
                assets = kept
                note = "Your keepers from this deck."
            }
        case .keptThisMonth:
            let start = YearMonth(date: Date()).startDate()
            let ids = modelContext.assetRecords(withDecision: .kept)
                .filter { ($0.decidedAt ?? .distantPast) >= start }
                .map(\.assetID)
            assets = photos.fetchAssets(withIDs: ids).filter { $0.mediaType == .image }
            if assets.isEmpty {
                let month = YearMonth(date: Date())
                assets = photos.fetchAssets(in: month, mediaTypes: [.image])
                note = assets.isEmpty ? "Keep a few photos this month to fill your Rewind." : "No keepers yet this month, so here's everything from \(month.title)."
            } else {
                note = "Photos you kept in \(YearMonth(date: Date()).title)."
            }
        case .favorites:
            assets = Array(photos.fetchSmartAlbum(.smartAlbumFavorites, mediaTypes: [.image]).prefix(60))
        }

        let sorted = assets.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        assetIDs = Self.sample(sorted.map(\.localIdentifier), max: RewindModel.maxPhotos)
        if sorted.count > RewindModel.maxPhotos {
            note = (note.map { $0 + " " } ?? "") + "Picked \(RewindModel.maxPhotos) of \(sorted.count)."
        }
    }

    /// Evenly spaced picks so long decks still tell the whole story.
    static func sample(_ ids: [String], max limit: Int) -> [String] {
        guard ids.count > limit, limit > 0 else { return ids }
        return (0..<limit).map { ids[$0 * ids.count / limit] }
    }

    private func save(_ url: URL) async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await RewindModel.saveToPhotos(url)
            Haptics.success()
            saveStatus = "Saved to Photos"
        } catch {
            Haptics.error()
            saveStatus = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

#Preview {
    NavigationStack { RewindPlayerView() }
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
