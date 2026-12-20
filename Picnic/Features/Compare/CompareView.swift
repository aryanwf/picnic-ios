import Photos
import SwiftData
import SwiftUI

/// Compare similar shots (spec N2): side by side for two, a 2×2 grid for three or more (paged by four),
/// with zoom and pan synced across tiles. Tap tiles to pick keepers, then keep them and archive the rest.
///
/// Reusable: `CompareView(assetIDs: ids, onDone: { ... })`. Pass `bestAssetID` to pre-select and crown a suggested keeper.
/// `onDone` is called after the decisions are saved, or when the user cancels.
struct CompareView: View {
    let assetIDs: [String]
    var bestAssetID: String?
    let onDone: () -> Void

    init(assetIDs: [String], bestAssetID: String? = nil, onDone: @escaping () -> Void) {
        self.assetIDs = assetIDs
        self.bestAssetID = bestAssetID
        self.onDone = onDone
    }

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    @State private var keepers: Set<String> = []
    @State private var page = 0
    @State private var didSeed = false
    @State private var isSaving = false
    @State private var assetsByID: [String: PHAsset] = [:]

    // Synced zoom / pan
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    private let pageSize = 4
    private let maxZoom: CGFloat = 5

    private var ids: [String] {
        var seen = Set<String>()
        return assetIDs.filter { seen.insert($0).inserted }
    }

    private var pageCount: Int { max(1, Int((Double(ids.count) / Double(pageSize)).rounded(.up))) }

    private var pageIDs: [String] {
        guard !ids.isEmpty else { return [] }
        let start = min(page * pageSize, ids.count - 1)
        return Array(ids[start..<min(start + pageSize, ids.count)])
    }

    private var archiveCount: Int { ids.count - keepers.count }

    var body: some View {
        VStack(spacing: Spacing.md) {
            header
            if ids.isEmpty {
                Spacer()
                Text("Nothing to compare")
                    .picnicDisplay(34)
                Spacer()
            } else {
                grid
                    .padding(.horizontal, Spacing.sm)
                controls
            }
        }
        .padding(.bottom, Spacing.md)
        .picnicBackground()
        .onAppear {
            guard !didSeed else { return }
            didSeed = true
            if let bestAssetID, ids.contains(bestAssetID) {
                keepers = [bestAssetID]
            }
        }
        .task(id: ids) {
            var map: [String: PHAsset] = [:]
            for asset in photos.fetchAssets(withIDs: ids) {
                map[asset.localIdentifier] = asset
            }
            assetsByID = map
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .center) {
            Button("Cancel", action: onDone)
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
            Spacer()
            VStack(spacing: 0) {
                Text("Compare")
                    .font(PicnicFont.display(26, italic: true, relativeTo: .headline))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text("Tap the ones to keep")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer()
            Button(zoom > 1 ? "Reset" : "Keep all") {
                if zoom > 1 {
                    resetZoom()
                } else {
                    Haptics.selection()
                    keepers = Set(ids)
                }
            }
            .font(PicnicFont.callout)
            .foregroundStyle(PicnicColor.lime)
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.sm)
    }

    private var grid: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 6
            let items = pageIDs
            let twoUp = items.count <= 2
            let columns = twoUp ? max(1, items.count) : 2
            let rows = twoUp ? 1 : 2
            let tileWidth = (proxy.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let tileHeight = (proxy.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            let tileSize = CGSize(width: max(1, tileWidth), height: max(1, tileHeight))

            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < items.count {
                                tile(items[index], size: tileSize)
                            } else {
                                Color.clear.frame(width: tileSize.width, height: tileSize.height)
                            }
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(zoomGesture(tileSize: tileSize))
        }
    }

    private func tile(_ id: String, size: CGSize) -> some View {
        let isKeeper = keepers.contains(id)
        let scale = zoom * pinch
        let offset = CGSize(width: pan.width + drag.width, height: pan.height + drag.height)

        return ZStack {
            LibraryImageView(
                assetID: id,
                pointSize: CGSize(width: size.width * 2, height: size.height * 2),
                contentMode: .fill
            )
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale)
            .offset(offset)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(isKeeper ? PicnicColor.keep : PicnicColor.stroke, lineWidth: isKeeper ? 4 : 1)
        }
        .overlay {
            if !isKeeper && !keepers.isEmpty {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Color.black.opacity(0.35))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if id == bestAssetID {
                Label("Best", systemImage: "crown.fill")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.onLime)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(PicnicColor.lime))
                    .padding(8)
            }
        }
        .overlay(alignment: .bottomLeading) {
            AssetSizeCaption(assetID: id)
                .padding(3)
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: isKeeper ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(isKeeper ? PicnicColor.keep : PicnicColor.archive.opacity(keepers.isEmpty ? 0 : 0.9))
                .background(Circle().fill(Color.black.opacity(isKeeper || !keepers.isEmpty ? 0.3 : 0)))
                .padding(8)
                .contentTransition(.symbolEffect(.replace))
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle(id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: id))
        .accessibilityValue(isKeeper ? "Keep" : "Archive")
        .accessibilityAddTraits(isKeeper ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Double-tap to toggle keep")
    }

    private var controls: some View {
        VStack(spacing: Spacing.sm) {
            if pageCount > 1 {
                HStack {
                    Button {
                        withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) { page = max(0, page - 1) }
                        resetZoom()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 40))
                    .disabled(page == 0)
                    .accessibilityLabel("Previous set")

                    Spacer()
                    Text("\(page * pageSize + 1)–\(min((page + 1) * pageSize, ids.count)) of \(ids.count)")
                        .font(PicnicFont.footnote.monospacedDigit())
                        .foregroundStyle(PicnicColor.textSecondary)
                    Spacer()

                    Button {
                        withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) { page = min(pageCount - 1, page + 1) }
                        resetZoom()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 40))
                    .disabled(page >= pageCount - 1)
                    .accessibilityLabel("Next set")
                }
                .padding(.horizontal, Spacing.screen)
            }

            Button(action: commit) {
                HStack(spacing: Spacing.xs) {
                    if isSaving {
                        ProgressView().tint(PicnicColor.onLime)
                    }
                    Text(commitTitle)
                }
            }
            .buttonStyle(.picnicPrimary)
            .disabled(keepers.isEmpty || isSaving)
            .padding(.horizontal, Spacing.screen)
        }
    }

    private var commitTitle: String {
        if keepers.isEmpty { return "Pick at least one keeper" }
        if archiveCount == 0 { return "Keep all \(keepers.count)" }
        return "Keep \(keepers.count), archive \(archiveCount)"
    }

    // MARK: Gestures

    private func zoomGesture(tileSize: CGSize) -> some Gesture {
        let magnify = MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                let newZoom = min(maxZoom, max(1, zoom * value.magnification))
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    zoom = newZoom
                    pan = newZoom == 1 ? .zero : clamped(pan, zoom: newZoom, tile: tileSize)
                }
            }

        let panGesture = DragGesture(minimumDistance: 12)
            .updating($drag) { value, state, _ in
                if zoom > 1 { state = value.translation }
            }
            .onEnded { value in
                guard zoom > 1 else { return }
                let moved = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    pan = clamped(moved, zoom: zoom, tile: tileSize)
                }
            }

        return magnify.simultaneously(with: panGesture)
    }

    private func clamped(_ value: CGSize, zoom: CGFloat, tile: CGSize) -> CGSize {
        let maxX = tile.width * (zoom - 1) / 2
        let maxY = tile.height * (zoom - 1) / 2
        return CGSize(width: min(maxX, max(-maxX, value.width)), height: min(maxY, max(-maxY, value.height)))
    }

    private func resetZoom() {
        withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
            zoom = 1
            pan = .zero
        }
    }

    // MARK: Actions

    private func toggle(_ id: String) {
        Haptics.selection()
        withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
            if keepers.contains(id) {
                keepers.remove(id)
            } else {
                keepers.insert(id)
            }
        }
    }

    private func commit() {
        guard !keepers.isEmpty, !isSaving else { return }
        isSaving = true
        let assets = photos.fetchAssets(withIDs: ids)
        for asset in assets {
            let decision: Decision = keepers.contains(asset.localIdentifier) ? .kept : .archived
            modelContext.setDecision(decision, for: asset)
        }
        if let bestAssetID {
            let group = modelContext.assetRecord(id: bestAssetID)?.similarGroup
            group?.resolved = true
        }
        do {
            try modelContext.save()
        } catch {
            print("CompareView: save failed: \(error)")
        }
        Haptics.success()
        isSaving = false
        onDone()
    }

    private func accessibilityLabel(for id: String) -> String {
        guard let asset = assetsByID[id] else { return "Photo" }
        var parts: [String] = [asset.isVideo ? "Video" : "Photo"]
        if let date = asset.creationDate {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        parts.append("\(asset.pixelWidth) by \(asset.pixelHeight)")
        if showFileSizes, let size = AssetSizeProvider.shared.size(for: id) {
            parts.append(size.spokenText)
        }
        if id == bestAssetID {
            parts.append("Suggested best shot")
        }
        return parts.joined(separator: ", ")
    }
}

#Preview {
    CompareView(assetIDs: [], onDone: {})
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
