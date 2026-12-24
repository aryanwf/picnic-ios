import SwiftData
import SwiftUI

/// "Keep only edits", steps 3 and 4: saves the confirmed edits one at a time, then sums up with
/// "Review in Archive" and an Undo for the run.
struct FlattenRunView: View {
    /// Called to close the cover. `true` asks for the Archive to open afterwards.
    let onClose: (Bool) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(PhotoLibraryService.self) private var photos

    @State private var model: FlattenRunModel
    @State private var isConfirmingUndo = false
    @State private var undoableCount = 0

    init(items: [EditedPhotoItem], onClose: @escaping (Bool) -> Void) {
        self.onClose = onClose
        _model = State(initialValue: FlattenRunModel(items: items))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.stage {
                case .running:
                    running
                case .finished:
                    summary
                }
            }
            .padding(.horizontal, Spacing.screen)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .picnicBackground()
            .navigationTitle("Keep only edits")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(model.stage == .running)
        .task { await model.start(context: modelContext) }
        .onChange(of: model.stage) { _, stage in
            if stage == .finished { refreshUndoable() }
        }
        .onChange(of: photos.changeToken) { _, _ in
            if model.stage == .finished { refreshUndoable() }
        }
        .confirmationDialog(
            "Undo this run?",
            isPresented: $isConfirmingUndo,
            titleVisibility: .visible
        ) {
            Button("Undo \(undoableCount) \(undoableCount == 1 ? "photo" : "photos")") {
                model.undo(context: modelContext)
                refreshUndoable()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The new copies go to the Archive and the originals come back. Nothing is deleted.")
        }
    }

    // MARK: Running

    private var running: some View {
        VStack(spacing: Spacing.lg) {
            Spacer(minLength: 0)
            if let item = model.currentItem {
                FlattenVersionImage(assetID: item.id, side: .edited, pointSize: CGSize(width: 220, height: 220))
                    .frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            VStack(spacing: Spacing.xs) {
                Text("Photo \(min(model.index + 1, model.items.count)) of \(model.items.count)")
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(phaseText)
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)

            ProgressView(value: model.overallProgress)
                .tint(PicnicColor.lime)
                .accessibilityLabel("Overall progress")
                .accessibilityValue("\(Int((model.overallProgress * 100).rounded())) percent")

            if model.savedBytes > 0 {
                Text("≈ \(ByteFormatter.string(model.savedBytes)) so far")
                    .font(PicnicFont.number(17))
                    .foregroundStyle(PicnicColor.lime)
                    .contentTransition(.numericText())
                    .picnicAnimation(Motion.smooth, value: model.savedBytes)
            }
            Spacer(minLength: 0)
            Button(model.stopRequested ? "Stopping after this photo…" : "Stop after this photo") {
                model.requestStop()
            }
            .buttonStyle(.picnicSecondary)
            .disabled(model.stopRequested)
            Text("Keep Picnic open. Each photo is finished before the next one starts.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.bottom, Spacing.md)
        }
    }

    private var phaseText: String {
        switch model.phase {
        case .preparing:
            return "Checking space"
        case let .downloading(value):
            return "Downloading from iCloud · \(Int((value * 100).rounded()))%"
        case .saving:
            return "Saving the edit"
        }
    }

    // MARK: Summary

    private var summary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Image(systemName: model.outcomes.isEmpty ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(model.outcomes.isEmpty ? PicnicColor.archive : PicnicColor.lime)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(headline)
                        .picnicDisplay(38)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if !model.outcomes.isEmpty {
                        Text("The originals are in the Archive. The space is freed when you empty it.")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                    if model.stoppedForSpace {
                        Text("Stopped early because the iPhone is running out of space. Empty the Archive, then run the rest.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.archive)
                    } else if model.skippedCount > 0 {
                        Text("\(model.skippedCount) not started, so they're unchanged.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                    if let undone = model.undoneCount {
                        Text(undone > 0
                             ? "Undone. \(undone) \(undone == 1 ? "original is" : "originals are") back, and the new copies are in the Archive."
                             : "Nothing left to undo: those originals are no longer in the Archive.")
                            .font(PicnicFont.subheadline)
                            .foregroundStyle(PicnicColor.lime)
                    }
                }

                if !model.failures.isEmpty {
                    failuresList
                }

                VStack(spacing: Spacing.sm) {
                    if !model.outcomes.isEmpty, model.undoneCount == nil {
                        Button {
                            onClose(true)
                        } label: {
                            Label("Review in Archive", systemImage: "archivebox")
                        }
                        .buttonStyle(.picnicPrimary)
                    }
                    if undoableCount > 0 {
                        Button {
                            isConfirmingUndo = true
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(.picnicSecondary)
                    }
                    Button("Done") { onClose(false) }
                        .buttonStyle(.picnicSecondary)
                }
            }
            .padding(.vertical, Spacing.lg)
        }
        .scrollIndicators(.hidden)
    }

    private var headline: String {
        let count = model.outcomes.count
        guard count > 0 else { return "Nothing was changed" }
        return "Saved ≈ \(ByteFormatter.string(model.savedBytes)) across \(count) \(count == 1 ? "photo" : "photos")"
    }

    private var failuresList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(model.failures.count) left as \(model.failures.count == 1 ? "it was" : "they were")")
                .picnicLabel()
            ForEach(model.failures) { failure in
                HStack(alignment: .top, spacing: Spacing.sm) {
                    FlattenVersionImage(assetID: failure.id, side: .edited, pointSize: CGSize(width: 44, height: 44))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(failure.message)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Spacing.sm)
    }

    private func refreshUndoable() {
        undoableCount = model.undoableCount(context: modelContext)
    }
}
