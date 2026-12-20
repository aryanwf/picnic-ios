import Photos
import SwiftData
import SwiftUI

/// Archive bin (spec §6.6). Presented as a sheet through `appState.showArchive()`.
///
/// A grid of archived items with their total size. Tap to select, restore or delete a selection,
/// or "Empty Archive" to delete everything through the system confirmation (items go to Recently Deleted).
/// Each successful cleanup records a `CleanupEvent`.
struct ArchiveView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(
        filter: #Predicate<AssetRecord> { $0.decisionRaw == "archived" },
        sort: [SortDescriptor(\AssetRecord.decidedAt, order: .reverse)]
    )
    private var archived: [AssetRecord]
    @Query private var cleanups: [CleanupEvent]

    @State private var selection: Set<String> = []
    @State private var isDeleting = false
    @State private var lastFreed: Int64?
    @State private var errorMessage: String?
    @State private var celebrate = 0

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 4)]

    private var totalBytes: Int64 {
        archived.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    private var selectedBytes: Int64 {
        archived.filter { selection.contains($0.assetID) }.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    private var freedBytes: Int64 {
        cleanups.reduce(Int64(0)) { $0 + $1.bytesFreed }
    }

    private var isSelecting: Bool { !selection.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if archived.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.lg) {
                            header
                            grid
                        }
                        .padding(.horizontal, Spacing.screen)
                        .padding(.bottom, 140)
                    }
                    bottomBar
                }

                if celebrate > 0 {
                    ConfettiView(particleCount: 70, duration: 2.6)
                        .id(celebrate)
                        .ignoresSafeArea()
                }
            }
            .picnicBackground()
            .navigationTitle("Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !archived.isEmpty {
                        Button(selection.count == archived.count ? "Deselect all" : "Select all") {
                            Haptics.selection()
                            if selection.count == archived.count {
                                selection.removeAll()
                            } else {
                                selection = Set(archived.map { $0.assetID })
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Couldn't delete", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task {
            await fillMissingSizes()
        }
    }

    // MARK: Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                AnimatedBytesLabel(bytes: isSelecting ? selectedBytes : totalBytes)
                    .font(PicnicFont.display(56))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(isSelecting
                     ? "\(selection.count) of \(archived.count) selected"
                     : "\(archived.count) \(archived.count == 1 ? "item" : "items") to free")
                    .picnicLabel()
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: Spacing.sm) {
                Image(systemName: "leaf.fill")
                    .foregroundStyle(PicnicColor.lime)
                AnimatedBytesLabel(bytes: freedBytes)
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Text("freed so far")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                Spacer()
            }
            .padding(Spacing.sm)
            .glassBackground(cornerRadius: Radius.sm)
            .accessibilityElement(children: .combine)

            if let lastFreed {
                Text("Nice! \(ByteFormatter.string(lastFreed)) freed.")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.lime)
                    .transition(.opacity)
            }

            Text("Nothing is deleted until you confirm. Deleted items stay in Recently Deleted for 30 days.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .padding(.top, Spacing.md)
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(archived) { record in
                ArchiveTile(
                    record: record,
                    isSelected: selection.contains(record.assetID),
                    isSelecting: isSelecting
                )
                .onTapGesture { toggle(record.assetID) }
                .contextMenu {
                    Button {
                        restore([record.assetID])
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        Task { await delete(ids: [record.assetID]) }
                    } label: {
                        Label("Delete now", systemImage: "trash")
                    }
                }
                .accessibilityAction(named: "Restore") { restore([record.assetID]) }
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: Spacing.xs) {
            if isSelecting {
                AdaptiveButtonRow(alignment: .center) {
                    Button {
                        restore(Array(selection))
                    } label: {
                        Label("Restore \(selection.count)", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.picnicSecondary)

                    Button {
                        let ids = Array(selection)
                        Task { await delete(ids: ids) }
                    } label: {
                        Label("Delete \(selection.count)", systemImage: "trash")
                    }
                    .buttonStyle(.picnicPrimary)
                }
            } else {
                Button {
                    let ids = archived.map { $0.assetID }
                    Task { await delete(ids: ids) }
                } label: {
                    HStack(spacing: Spacing.xs) {
                        if isDeleting {
                            ProgressView().tint(PicnicColor.onLime)
                        } else {
                            Image(systemName: "trash")
                        }
                        Text("Empty Archive · \(ByteFormatter.string(totalBytes))")
                    }
                }
                .buttonStyle(.picnicPrimary)
            }
        }
        .disabled(isDeleting)
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.md)
        .background {
            LinearGradient(colors: [PicnicColor.bg.opacity(0), PicnicColor.bg.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "archivebox")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(PicnicColor.lime)
            Text("Archive is empty")
                .picnicDisplay(40)
            Text("Swipe left on photos you don't need. They wait here until you empty the archive.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
            if freedBytes > 0 {
                VStack(spacing: 2) {
                    AnimatedBytesLabel(bytes: freedBytes)
                        .font(PicnicFont.display(44))
                        .foregroundStyle(PicnicColor.lime)
                    Text("freed so far")
                        .picnicLabel()
                }
                .padding(.top, Spacing.md)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    private func toggle(_ id: String) {
        Haptics.selection()
        withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        }
    }

    private func restore(_ ids: [String]) {
        let set = Set(ids)
        withAnimation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion)) {
            for record in archived where set.contains(record.assetID) {
                record.decision = .undecided
            }
            selection.subtract(set)
        }
        try? modelContext.save()
        Haptics.selection()
    }

    private func delete(ids: [String]) async {
        guard !ids.isEmpty, !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }

        let idSet = Set(ids)
        let records = archived.filter { idSet.contains($0.assetID) }

        do {
            let result = try await photos.deleteAssets(withIDs: ids)
            switch result {
            case .cancelled:
                Haptics.warning()
            case .deleted(let count):
                let stillThere = Set(photos.fetchAssets(withIDs: ids).map { $0.localIdentifier })
                let gone = records.filter { !stillThere.contains($0.assetID) }
                let freed = gone.reduce(Int64(0)) { $0 + $1.byteSize }
                if count > 0 && !gone.isEmpty {
                    modelContext.insert(CleanupEvent(assetCount: gone.count, bytesFreed: freed))
                }
                withAnimation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion)) {
                    for record in gone {
                        modelContext.delete(record)
                    }
                    selection.subtract(idSet)
                    lastFreed = count > 0 ? freed : nil
                }
                try? modelContext.save()
                if count > 0 {
                    Haptics.success()
                    celebrate += 1
                }
            }
        } catch {
            Haptics.error()
            errorMessage = error.localizedDescription
        }
    }

    /// Computes sizes for archived items whose size is still unknown (off the main thread).
    private func fillMissingSizes() async {
        let missing = archived.filter { $0.byteSize == 0 }.map { $0.assetID }
        guard !missing.isEmpty else { return }
        let service = photos
        let sizes: [String: Int64] = await Task.detached(priority: .utility) { () -> [String: Int64] in
            var result: [String: Int64] = [:]
            for asset in service.fetchAssets(withIDs: missing) {
                result[asset.localIdentifier] = PhotoLibraryService.byteSize(of: asset)
            }
            return result
        }.value
        guard !sizes.isEmpty else { return }
        for record in archived {
            if let size = sizes[record.assetID], size > 0 {
                record.byteSize = size
            }
        }
        try? modelContext.save()
    }
}

/// One archived thumbnail with its size and selection state.
private struct ArchiveTile: View {
    let record: AssetRecord
    let isSelected: Bool
    let isSelecting: Bool

    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    private var isVideo: Bool { record.mediaType == PHAssetMediaType.video.rawValue }
    private var showsSize: Bool { showFileSizes && record.byteSize > 0 }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                LibraryImageView(assetID: record.assetID, pointSize: CGSize(width: 130, height: 130))
            }
            .overlay {
                if isSelected {
                    PicnicColor.lime.opacity(0.18)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? PicnicColor.lime : Color.clear, lineWidth: 3)
            }
            .overlay(alignment: .topTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSelected ? PicnicColor.lime : Color.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isVideo || showsSize {
                    HStack(spacing: 3) {
                        if isVideo {
                            Image(systemName: "play.fill")
                        }
                        if showsSize {
                            Text(ByteFormatter.string(record.byteSize))
                                .monospacedDigit()
                        }
                    }
                    .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                    .padding(5)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilityText: String {
        var parts: [String] = [record.mediaType == PHAssetMediaType.video.rawValue ? "Video" : "Photo"]
        if let date = record.creationDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if record.byteSize > 0 {
            parts.append(ByteFormatter.string(record.byteSize))
        }
        return parts.joined(separator: ", ")
    }
}

#Preview {
    ArchiveView()
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
