import Photos
import SwiftData
import SwiftUI

/// Full-screen swipe deck (spec §6.3). Presented by `RootView` when `appState.activeDeck` is set.
///
/// Gestures: right = keep, left = archive, up = maybe later, double-tap = favorite, tap = full screen,
/// long-press = sort into album. The dock mirrors them, plus multi-level undo and info.
/// A video on the top card plays inline (see `VideoAutoplayController`).
struct SwiperView: View {
    let deck: DeckSource

    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @AppStorage(AppSettings.Key.videoMuted) private var videoMuted = true
    @AppStorage(AppSettings.Key.videoAutoplay) private var autoplayRaw = VideoAutoplayMode.on.rawValue
    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    @State private var model: SwiperModel
    @State private var autoplay = VideoAutoplayController()
    @State private var dragOffset: CGSize = .zero
    @State private var cardOpacity: Double = 1
    @State private var armedAction: SwipeAction?
    @State private var isAnimatingOut = false
    @State private var heartTrigger = 0
    @State private var summary: SessionSummaryStats?
    @State private var zoomItem: SwiperAssetItem?
    @State private var albumItem: SwiperAssetItem?
    @State private var infoItem: SwiperAssetItem?
    @State private var toast: String?
    @State private var cardSize: CGSize = CGSize(width: 360, height: 560)

    /// Horizontal / vertical distance at which a drag commits.
    private let threshold: CGFloat = 110

    init(deck: DeckSource) {
        self.deck = deck
        _model = State(initialValue: SwiperModel(deck: deck))
    }

    private var reduceMotion: Bool { systemReduceMotion || gentleMode }
    private var autoplayMode: VideoAutoplayMode { VideoAutoplayMode(storedValue: autoplayRaw) }

    var body: some View {
        ZStack {
            PicnicBackground(tint: model.tint, intensity: gentleMode ? 0.6 : 1)

            if let summary {
                SessionSummaryView(
                    stats: summary,
                    onReviewArchive: reviewArchive,
                    onDone: { appState.closeDeck() }
                )
                .transition(.opacity)
            } else if model.isLoading {
                ProgressView()
                    .tint(PicnicColor.textSecondary)
            } else if model.assets.isEmpty {
                emptyState
            } else {
                swipeContent
            }
        }
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: summary)
        .task {
            model.mutedTint = gentleMode
            autoplay.configure(manager: photos.imageManager)
            autoplay.setMuted(videoMuted)
            autoplay.setMode(autoplayMode)
            await model.load(photos: photos, context: modelContext)
            syncAutoplay()
        }
        .onChange(of: model.isFinished) { _, finished in
            if finished && summary == nil {
                Haptics.success()
                summary = model.finishSession(deckFinished: true)
            }
        }
        .onChange(of: model.current?.localIdentifier) { _, _ in
            syncAutoplay()
        }
        .onChange(of: videoMuted) { _, muted in
            autoplay.setMuted(muted)
        }
        .onChange(of: autoplayRaw) { _, _ in
            autoplay.setMode(autoplayMode)
            syncAutoplay()
        }
        .onChange(of: summary != nil) { _, hasSummary in
            if hasSummary { autoplay.release() }
        }
        .onChange(of: zoomItem?.id) { _, id in
            if id == nil {
                autoplay.resume(.fullScreen)
            } else {
                autoplay.suspend(.fullScreen)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                autoplay.resume(.background)
            } else {
                autoplay.suspend(.background)
            }
        }
        .onAppear {
            autoplay.resume(.hidden)
            syncAutoplay()
        }
        .onDisappear {
            model.stopCaching()
            autoplay.suspend(.hidden)
            autoplay.release()
        }
        .fullScreenCover(item: $zoomItem) { item in
            let assetID = item.id
            PhotoZoomView(
                asset: item.asset,
                startTime: autoplay.currentTime(for: assetID),
                onClose: { time in autoplay.continueFrom(time, for: assetID) }
            )
            .environment(photos)
        }
        .sheet(item: $albumItem) { item in
            AlbumPickerSheet(assetID: item.id) { title in
                showToast("Added to \(title)")
                if model.current?.localIdentifier == item.id {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        throwCard(.keep)
                    }
                }
            }
            .environment(photos)
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(item: $infoItem) { item in
            AssetInfoSheet(asset: item.asset)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: Layout

    private var swipeContent: some View {
        VStack(spacing: Spacing.md) {
            topBar
            cardStack
                .padding(.horizontal, Spacing.md)
            actionDock
        }
        .padding(.bottom, Spacing.xs)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.xs)
                    .glassCapsule()
                    .padding(.top, 70)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var topBar: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Button(action: exitDeck) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 40))
                .accessibilityLabel("Close")

                Spacer(minLength: 0)

                VStack(spacing: 0) {
                    Text(deck.title)
                        .font(PicnicFont.display(22, italic: true, relativeTo: .headline))
                        .foregroundStyle(PicnicColor.textPrimary)
                        .lineLimit(1)
                    Text("\(min(model.index + 1, model.total)) of \(model.total)")
                        .font(PicnicFont.caption.monospacedDigit())
                        .foregroundStyle(PicnicColor.textSecondary)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 0)

                Button {
                    if let asset = model.current { infoItem = SwiperAssetItem(asset: asset) }
                } label: {
                    Image(systemName: "info")
                }
                .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 40))
                .accessibilityLabel("Photo info")
            }

            progressBar

            HStack {
                Label("\(model.keptCount)", systemImage: "checkmark")
                    .foregroundStyle(PicnicColor.keep)
                Label("\(model.archivedCount)", systemImage: "xmark")
                    .foregroundStyle(PicnicColor.archive)
                if model.laterCount > 0 {
                    Label("\(model.laterCount)", systemImage: "clock")
                        .foregroundStyle(PicnicColor.album)
                }
                Spacer()
                Text("\(ByteFormatter.string(model.bytesMarked)) marked")
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            .font(PicnicFont.caption.monospacedDigit())
            .contentTransition(.numericText())
            .picnicAnimation(Motion.snappy, value: model.index)
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.xs)
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(PicnicColor.stroke)
                Capsule()
                    .fill(PicnicColor.lime)
                    .frame(width: max(4, proxy.size.width * model.progress))
            }
        }
        .frame(height: 4)
        .picnicAnimation(Motion.smooth, value: model.progress)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((model.progress * 100).rounded())) percent sorted")
    }

    private var cardStack: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                ForEach(Array(model.visibleAssets.enumerated()), id: \.element.localIdentifier) { depth, asset in
                    card(asset, depth: depth, size: size)
                        .zIndex(Double(SwiperModel.visibleCount - depth))
                        .transition(.identity)
                }
                HeartBurstView(trigger: heartTrigger, reduceMotion: reduceMotion)
                    .zIndex(100)
            }
            .frame(width: size.width, height: size.height)
            .onAppear { updateCardSize(size) }
            .onChange(of: size) { _, newSize in updateCardSize(newSize) }
        }
    }

    @ViewBuilder
    private func card(_ asset: PHAsset, depth: Int, size: CGSize) -> some View {
        let isTop = depth == 0
        let base = SwipeCardView(
            asset: asset,
            image: model.images[asset.localIdentifier],
            isFavorite: model.isFavorite(asset),
            dragOffset: isTop ? dragOffset : .zero,
            threshold: threshold,
            showsStamps: isTop,
            autoplay: isTop && autoplayMode != .off ? autoplay : nil,
            reduceMotion: reduceMotion,
            showsSize: isTop && showFileSizes,
            size: AssetSizeProvider.shared.size(for: asset.localIdentifier),
            isShrunkCopy: model.isShrunkCopy(asset)
        )
        .frame(width: size.width, height: size.height)

        if isTop {
            base
                .rotationEffect(.degrees(reduceMotion ? 0 : rotation), anchor: .bottom)
                .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(-dragOffset.height / 40)), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                .offset(reduceMotion ? reducedOffset : dragOffset)
                .opacity(cardOpacity)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                .onTapGesture(count: 2) { favorite() }
                .onTapGesture { zoomItem = SwiperAssetItem(asset: asset) }
                .onLongPressGesture(minimumDuration: 0.45) {
                    Haptics.impact(.medium)
                    albumItem = SwiperAssetItem(asset: asset)
                }
                .gesture(dragGesture)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.accessibilityLabel(for: asset))
                .accessibilityHint("Swipe right to keep, left to archive, up for later. Use the actions rotor for more.")
                .accessibilityAddTraits(.isImage)
                .accessibilityAction(named: "Keep") { throwCard(.keep) }
                .accessibilityAction(named: "Archive") { throwCard(.archive) }
                .accessibilityAction(named: "Maybe later") { throwCard(.later) }
                .accessibilityAction(named: model.isFavorite(asset) ? "Remove favorite" : "Favorite") { favorite() }
                .accessibilityAction(named: "Add to album") { albumItem = SwiperAssetItem(asset: asset) }
                .accessibilityAction(named: "Undo") { undo() }
                .accessibilityAction(named: "View full screen") { zoomItem = SwiperAssetItem(asset: asset) }
                .accessibilityActions {
                    if asset.isVideo && autoplayMode != .off {
                        Button(autoplay.isUserPaused ? "Play" : "Pause") { autoplay.togglePause() }
                        Button(videoMuted ? "Unmute" : "Mute") { videoMuted.toggle() }
                    }
                }
        } else {
            let peek = depth == 1 ? min(1, dragDistance / threshold) : 0
            let scale = depth == 1
                ? Motion.nextCardScale + (1 - Motion.nextCardScale) * peek
                : Motion.nextCardScale - 0.05
            base
                .scaleEffect(scale)
                .offset(y: CGFloat(depth) * 14 * (1 - peek))
                .opacity(depth == 1 ? 1 : 0.7)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var actionDock: some View {
        HStack(spacing: Spacing.sm) {
            Button { throwCard(.archive) } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.archive, size: 60))
            .accessibilityLabel("Archive")

            Button(action: undo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 46))
            .disabled(!model.canUndo)
            .opacity(model.canUndo ? 1 : 0.4)
            .accessibilityLabel("Undo")

            Button(action: favorite) {
                Image(systemName: isCurrentFavorite ? "heart.fill" : "heart")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.favorite, size: 46))
            .accessibilityLabel(isCurrentFavorite ? "Remove favorite" : "Favorite")

            Button {
                if let asset = model.current { albumItem = SwiperAssetItem(asset: asset) }
            } label: {
                Image(systemName: "rectangle.stack.badge.plus")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.album, size: 46))
            .accessibilityLabel("Add to album")

            Button { throwCard(.keep) } label: {
                Image(systemName: "checkmark")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.lime, size: 60, filled: true))
            .accessibilityLabel("Keep")
        }
        .padding(Spacing.xs)
        .glassCapsule()
        .disabled(isAnimatingOut)
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(PicnicColor.lime)
            Text("All sorted here")
                .picnicDisplay(40)
            Text("Nothing left to swipe in \(deck.title). Pick another deck or check back tomorrow.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
            Button("Done") { appState.closeDeck() }
                .buttonStyle(.picnicPrimary(fullWidth: false))
        }
        .padding(Spacing.xl)
    }

    // MARK: Drag

    private var rotation: Double {
        let degrees = Double(dragOffset.width / 18)
        return max(-Motion.cardMaxRotation, min(Motion.cardMaxRotation, degrees))
    }

    private var dragDistance: CGFloat {
        max(abs(dragOffset.width), -dragOffset.height)
    }

    /// With reduced motion the card only moves a little, so the stamps still show.
    private var reducedOffset: CGSize {
        CGSize(width: dragOffset.width * 0.25, height: dragOffset.height * 0.25)
    }

    private var isCurrentFavorite: Bool {
        guard let asset = model.current else { return false }
        return model.isFavorite(asset)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !isAnimatingOut else { return }
                if dragOffset == .zero { Haptics.prepare() }
                dragOffset = value.translation
                let action = swipeAction(for: value.translation, threshold: threshold)
                if action != armedAction {
                    if action != nil { Haptics.threshold() }
                    armedAction = action
                }
            }
            .onEnded { value in
                guard !isAnimatingOut else { return }
                armedAction = nil
                let action = swipeAction(for: value.translation, threshold: threshold)
                    ?? swipeAction(for: value.predictedEndTranslation, threshold: threshold * 2.2)
                if let action {
                    throwCard(action)
                } else {
                    withAnimation(Motion.resolve(Motion.card, reduceMotion: reduceMotion)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private func swipeAction(for translation: CGSize, threshold: CGFloat) -> SwipeAction? {
        if -translation.height > threshold && -translation.height > abs(translation.width) {
            return .later
        }
        if translation.width > threshold { return .keep }
        if translation.width < -threshold { return .archive }
        return nil
    }

    private func offscreenOffset(for action: SwipeAction) -> CGSize {
        let width = max(cardSize.width, 320) * 1.6
        let height = max(cardSize.height, 500) * 1.4
        switch action {
        case .keep: return CGSize(width: width, height: dragOffset.height + 40)
        case .archive: return CGSize(width: -width, height: dragOffset.height + 40)
        case .later: return CGSize(width: dragOffset.width, height: -height)
        }
    }

    // MARK: Actions

    private func throwCard(_ action: SwipeAction) {
        guard !isAnimatingOut, model.current != nil, summary == nil else { return }
        isAnimatingOut = true
        Haptics.success()

        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.18)) {
                cardOpacity = 0
            } completion: {
                finishThrow(action)
            }
        } else {
            let target = offscreenOffset(for: action)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                dragOffset = target
            } completion: {
                finishThrow(action)
            }
        }
    }

    private func finishThrow(_ action: SwipeAction) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dragOffset = .zero
            cardOpacity = 1
            model.commit(action)
        }
        isAnimatingOut = false
    }

    private func undo() {
        guard model.canUndo, !isAnimatingOut else { return }
        Haptics.selection()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        var undone: SwipeAction?
        withTransaction(transaction) {
            undone = model.undo()
        }
        guard let undone else { return }

        // Bring the card back from where it went.
        withTransaction(transaction) {
            if reduceMotion {
                cardOpacity = 0
            } else {
                dragOffset = offscreenOffset(for: undone)
            }
        }
        DispatchQueue.main.async {
            withAnimation(Motion.resolve(Motion.card, reduceMotion: reduceMotion)) {
                dragOffset = .zero
                cardOpacity = 1
            }
        }
    }

    private func favorite() {
        guard model.current != nil else { return }
        let isFavorite = model.toggleFavorite()
        if isFavorite {
            heartTrigger += 1
            Haptics.impact(.medium)
        } else {
            Haptics.selection()
        }
    }

    private func exitDeck() {
        // Closing mid-throw would drop the card's decision before `commit` saves it.
        guard !isAnimatingOut else { return }
        if summary != nil || model.sortedCount == 0 && model.favoritedCount == 0 {
            appState.closeDeck()
            return
        }
        summary = model.finishSession(deckFinished: false)
    }

    private func reviewArchive() {
        appState.closeDeck()
        let state = appState
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            state.isArchivePresented = true
        }
    }

    private func showToast(_ message: String) {
        withPicnicAnimation(Motion.snappy) { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if toast == message {
                withPicnicAnimation(Motion.smooth) { toast = nil }
            }
        }
    }

    /// Points the inline player at the current top card.
    private func syncAutoplay() {
        guard summary == nil, !model.isLoading else { return }
        autoplay.update(current: model.current, upcoming: model.upcomingAssets)
    }

    private func updateCardSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        cardSize = size
        model.imagePixelSize = CGSize(width: size.width * displayScale, height: size.height * displayScale)
    }
}

#Preview {
    SwiperView(deck: .screenshots)
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
