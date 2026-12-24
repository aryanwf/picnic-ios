import SwiftData
import SwiftUI

/// "Keep only edits", step 1: every edited photo with its saving, shown as the edit or the original.
/// Nothing is selected to begin with. "Select all" asks first, and the next step asks again.
struct FlattenReviewView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var model = EditedPhotosModel()
    @State private var selection: Set<String> = []
    @State private var side: FlattenSide = .edited
    @State private var comparing: EditedPhotoItem?
    @State private var isConfirmingSelectAll = false
    @State private var isShowingConfirm = false
    @State private var runItems: FlattenRunItems?
    @State private var openArchiveAfterRun = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 4)]

    private var selectedItems: [EditedPhotoItem] {
        model.items.filter { selection.contains($0.id) }
    }

    private var selectedSaving: Int64 {
        selectedItems.reduce(Int64(0)) { $0 + $1.estimatedSaving }
    }

    private var isLoadedWithItems: Bool {
        model.state == .loaded && !model.items.isEmpty
    }

    private var scanProgress: Double? {
        if case let .scanning(value) = model.state { return value }
        return nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            switch model.state {
            case .idle, .scanning:
                scanning
            case .loaded:
                if model.items.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            header
                            sidePicker
                            grid
                            skippedNote
                            FlattenFineprint()
                        }
                        .padding(.horizontal, Spacing.screen)
                        .padding(.top, Spacing.sm)
                        .padding(.bottom, 140)
                    }
                    .scrollIndicators(.hidden)
                    bottomBar
                }
            }
        }
        .picnicBackground()
        .navigationTitle("Edited photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isLoadedWithItems {
                    if selection.count == model.items.count {
                        Button("Deselect all") {
                            Haptics.selection()
                            selection.removeAll()
                        }
                    } else {
                        Button("Select all") { isConfirmingSelectAll = true }
                    }
                }
            }
        }
        .task(id: photos.changeToken) {
            // Not while a run is saving: every new copy changes the library.
            guard runItems == nil else { return }
            await reload()
        }
        .confirmationDialog(
            "Select all \(model.items.count) edited photos?",
            isPresented: $isConfirmingSelectAll,
            titleVisibility: .visible
        ) {
            Button("Select all \(model.items.count)") {
                Haptics.selection()
                selection = Set(model.items.map(\.id))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Look through them first if you can. You'll still confirm before anything changes.")
        }
        .sheet(item: $comparing) { item in
            FlattenCompareSheet(
                item: item,
                isSelected: selection.contains(item.id),
                onToggle: { toggle(item.id) }
            )
        }
        .sheet(isPresented: $isShowingConfirm) {
            FlattenConfirmSheet(items: selectedItems) {
                let items = selectedItems
                isShowingConfirm = false
                // Start once the sheet is gone, so the run cover isn't presented over it.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    runItems = FlattenRunItems(items: items)
                }
            }
        }
        .fullScreenCover(item: $runItems, onDismiss: runDismissed) { run in
            FlattenRunView(items: run.items) { openArchive in
                openArchiveAfterRun = openArchive
                runItems = nil
            }
        }
    }

    // MARK: Pieces

    private var scanning: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
                .controlSize(.large)
                .tint(PicnicColor.lime)
            Text("Looking for edited photos")
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.textPrimary)
            if let value = scanProgress, value > 0 {
                Text("\(Int((value * 100).rounded()))%")
                    .font(PicnicFont.number(15))
                    .foregroundStyle(PicnicColor.textSecondary)
                    .monospacedDigit()
            }
            Text("Only sizes are read. Nothing changes.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(PicnicColor.lime)
                .accessibilityHidden(true)
            Text("No edited photos to tidy")
                .picnicDisplay(34)
                .multilineTextAlignment(.center)
            Text("None of your edited photos are keeping a separate original right now.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
            skippedNote
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(selection.isEmpty ? "≈ \(ByteFormatter.string(model.scan.totalSaving))" : "≈ \(ByteFormatter.string(selectedSaving))")
                .font(PicnicFont.display(52))
                .foregroundStyle(PicnicColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(selection.isEmpty
                 ? "could be freed across \(model.items.count) edited \(model.items.count == 1 ? "photo" : "photos")"
                 : "\(selection.count) of \(model.items.count) selected")
                .picnicLabel()
            Text("Tap the photos whose edit you want to keep for good. Long-press to compare.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
                .padding(.top, Spacing.xxs)
        }
        .accessibilityElement(children: .combine)
        .picnicAnimation(Motion.snappy, value: selection.count)
    }

    private var sidePicker: some View {
        Picker("Show", selection: $side) {
            ForEach(FlattenSide.allCases) { side in
                Text(side.title).tag(side)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Show the edited versions or the originals")
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(model.items) { item in
                FlattenTile(item: item, side: side, isSelected: selection.contains(item.id))
                    .onTapGesture { toggle(item.id) }
                    .accessibilityAction { toggle(item.id) }
                    .contextMenu {
                        Button {
                            comparing = item
                        } label: {
                            Label("Compare", systemImage: "rectangle.split.2x1")
                        }
                    }
                    .accessibilityAction(named: "Compare edit and original") { comparing = item }
            }
        }
    }

    @ViewBuilder
    private var skippedNote: some View {
        let scan = model.scan
        if scan.skippedCount > 0 {
            let parts = [
                scan.skippedLivePhotos > 0 ? "\(scan.skippedLivePhotos) Live \(scan.skippedLivePhotos == 1 ? "Photo" : "Photos")" : nil,
                scan.skippedVideos > 0 ? "\(scan.skippedVideos) \(scan.skippedVideos == 1 ? "video" : "videos")" : nil,
                scan.skippedRawPairs > 0 ? "\(scan.skippedRawPairs) RAW \(scan.skippedRawPairs == 1 ? "photo" : "photos")" : nil
            ].compactMap { $0 }
            Text("Left as they are: \(parts.joined(separator: ", ")). Keeping only their edit would lose the motion, the video's original or the RAW file.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: Spacing.xs) {
            if !selection.isEmpty {
                AdaptiveButtonRow(alignment: .center) {
                    Button("Clear") {
                        Haptics.selection()
                        selection.removeAll()
                    }
                    .buttonStyle(.picnicSecondary(fullWidth: false))

                    Button {
                        isShowingConfirm = true
                    } label: {
                        Text("Review \(selection.count) · ≈ \(ByteFormatter.string(selectedSaving))")
                    }
                    .buttonStyle(.picnicPrimary)
                    .accessibilityLabel("Continue with \(selection.count) selected, about \(ByteFormatter.spoken(selectedSaving))")
                    .accessibilityHint("Shows what will happen. Nothing changes yet.")
                }
                .picnicTransition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity)
        .background {
            if !selection.isEmpty {
                LinearGradient(colors: [PicnicColor.bg.opacity(0), PicnicColor.bg.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: selection.isEmpty)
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

    private func reload() async {
        guard photos.authorization == .authorized else { return }
        await model.reload(context: modelContext)
        let present = Set(model.items.map(\.id))
        selection.formIntersection(present)
    }

    private func runDismissed() {
        selection.removeAll()
        Task { await reload() }
        if openArchiveAfterRun {
            openArchiveAfterRun = false
            appState.showArchive()
        }
    }
}

/// The confirmed selection handed to the run cover.
struct FlattenRunItems: Identifiable {
    let id = UUID()
    let items: [EditedPhotoItem]
}

/// One edited photo: the chosen side, its saving and whether it's selected.
private struct FlattenTile: View {
    let item: EditedPhotoItem
    let side: FlattenSide
    let isSelected: Bool

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                FlattenVersionImage(assetID: item.id, side: side, pointSize: CGSize(width: 130, height: 130))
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
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isSelected ? PicnicColor.lime : Color.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if side == .original {
                    Text("Original")
                        .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let saving = item.savingText {
                    Text("−\(saving)")
                        .font(PicnicFont.ui(10, weight: .semibold, relativeTo: .caption2))
                        .monospacedDigit()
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
            .accessibilityHint(isSelected ? "Double-tap to deselect." : "Double-tap to select.")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilityText: String {
        var parts = ["Edited photo"]
        if let date = item.creationDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if item.estimatedSaving > 0 {
            parts.append("saves about \(ByteFormatter.spoken(item.estimatedSaving))")
        }
        if side == .original {
            parts.append("showing the original")
        }
        return parts.joined(separator: ", ")
    }
}

/// One photo, big: the edit and the original side by side, or one at a time.
struct FlattenCompareSheet: View {
    let item: EditedPhotoItem
    let isSelected: Bool
    let onToggle: () -> Void

    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable, Identifiable {
        case sideBySide, edited, original
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sideBySide: return "Side by side"
            case .edited: return "Edited"
            case .original: return "Original"
            }
        }
    }

    @State private var mode: Mode = .sideBySide

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Picker("View", selection: $mode) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    images

                    sizes

                    Button {
                        onToggle()
                        dismiss()
                    } label: {
                        Label(isSelected ? "Deselect" : "Select this photo", systemImage: isSelected ? "circle" : "checkmark.circle.fill")
                    }
                    .buttonStyle(.picnicPrimary)

                    FlattenFineprint()
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .picnicBackground(animated: false)
            .navigationTitle(item.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Edited photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var images: some View {
        switch mode {
        case .sideBySide:
            HStack(spacing: Spacing.xs) {
                labelled(.original)
                labelled(.edited)
            }
        case .edited:
            labelled(.edited)
        case .original:
            labelled(.original)
        }
    }

    private func labelled(_ side: FlattenSide) -> some View {
        VStack(spacing: Spacing.xxs) {
            Color.clear
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay {
                    FlattenVersionImage(assetID: item.id, side: side, pointSize: CGSize(width: 400, height: 400), contentMode: .fit)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            Text(side == .edited ? "Edited · kept" : "Original · to the Archive")
                .font(PicnicFont.caption)
                .foregroundStyle(side == .edited ? PicnicColor.lime : PicnicColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side == .edited ? "The edited version, which is kept" : "The original, which would go to the Archive")
        .accessibilityAddTraits(.isImage)
    }

    private var aspectRatio: CGFloat {
        guard item.pixelWidth > 0, item.pixelHeight > 0 else { return 1 }
        return CGFloat(item.pixelWidth) / CGFloat(item.pixelHeight)
    }

    private var sizes: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            if let total = item.totalBytes {
                row("Now (original and edit)", ByteFormatter.string(total))
            }
            if let edit = item.editBytes {
                row("Edit only", ByteFormatter.string(edit))
            }
            row("Saves about", item.savingText ?? "Unknown")
        }
        .glassCard(padding: Spacing.sm)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(PicnicColor.textSecondary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(PicnicColor.textPrimary)
        }
        .font(PicnicFont.subheadline)
        .accessibilityElement(children: .combine)
    }
}
