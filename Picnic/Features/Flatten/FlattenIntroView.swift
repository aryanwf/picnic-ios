import SwiftData
import SwiftUI
import UIKit

/// "Keep only edits", step 0: what the feature does and what it can't keep, before anything is scanned.
/// Pushed from Explore. It's deliberately its own flow, away from the swiper, the basket and Shrink.
struct FlattenIntroView: View {
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @State private var lastRun: FlattenRunRecord?
    @State private var undoableCount = 0
    @State private var isConfirmingUndo = false
    @State private var undoMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                header
                explanation
                steps
                FlattenFineprint()
                access
                if undoableCount > 0, lastRun != nil {
                    lastRunCard
                }
                if let undoMessage {
                    Text(undoMessage)
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.lime)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .scrollIndicators(.hidden)
        .picnicBackground()
        .navigationTitle("Edited photos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: photos.changeToken) { refreshLastRun() }
        .confirmationDialog(
            "Undo the last run?",
            isPresented: $isConfirmingUndo,
            titleVisibility: .visible
        ) {
            Button("Undo \(undoableCount) \(undoableCount == 1 ? "photo" : "photos")") {
                guard let lastRun else { return }
                let count = FlattenUndo.undo(lastRun, context: modelContext)
                undoMessage = count > 0 ? "Done. The originals are back and the new copies are in the Archive." : nil
                refreshLastRun()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The new copies go to the Archive and the originals come back. Nothing is deleted.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Keep only edits")
                .picnicDisplay(44)
                .accessibilityAddTraits(.isHeader)
            Text("Edited photos quietly keep their original too.")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label {
                Text("When you edit a photo, Photos saves the untouched original next to the edit so you can revert. Each edited photo can take nearly twice the space.")
            } icon: {
                Image(systemName: "square.on.square")
                    .foregroundStyle(PicnicColor.lavender)
            }
            Label {
                Text("This saves each edit you pick as a new photo and moves the original to the Archive.")
            } icon: {
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(PicnicColor.lime)
            }
        }
        .font(PicnicFont.subheadline)
        .foregroundStyle(PicnicColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("How it works")
                .picnicLabel()
            FlattenStepRow(number: 1, text: "Compare each edit with its original. Nothing is selected for you.")
            FlattenStepRow(number: 2, text: "Confirm. Each edit becomes a new photo with the same date, place, favorite and albums.")
            FlattenStepRow(number: 3, text: "The originals wait in the Archive. Nothing is deleted until you empty it.")
        }
    }

    @ViewBuilder
    private var access: some View {
        switch photos.authorization {
        case .authorized:
            NavigationLink {
                FlattenReviewView()
            } label: {
                Text("Find edited photos")
            }
            .buttonStyle(.picnicPrimary)
            .accessibilityHint("Looks for edited photos. Nothing changes until you confirm.")
        case .limited:
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("This needs full photo access, so the new copies can go into the same albums as the originals.")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.picnicSecondary)
            }
        case .notDetermined:
            Button("Allow photo access") {
                Task { await photos.requestAuthorization() }
            }
            .buttonStyle(.picnicPrimary)
        case .denied, .restricted:
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Picnic can't see your photos. Allow access in Settings to use this.")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.picnicSecondary)
            }
        }
    }

    private var lastRunCard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Last run")
                .picnicLabel()
            Text("\(undoableCount) \(undoableCount == 1 ? "original is" : "originals are") still in the Archive and can be put back.")
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textPrimary)
            Button {
                isConfirmingUndo = true
            } label: {
                Label("Undo last run", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.picnicSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func refreshLastRun() {
        lastRun = FlattenRunStore.load()
        if let lastRun {
            undoableCount = FlattenUndo.undoable(lastRun, context: modelContext).count
        } else {
            undoableCount = 0
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

/// The calm line about what Photos keeps to itself.
struct FlattenFineprint: View {
    var body: some View {
        Label {
            Text("Photos-only extras aren't kept: face tags, edit history and Live effects.")
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(PicnicFont.footnote)
        .foregroundStyle(PicnicColor.textSecondary)
        .accessibilityElement(children: .combine)
    }
}

private struct FlattenStepRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text("\(number)")
                .font(PicnicFont.number(15))
                .foregroundStyle(PicnicColor.onLime)
                .frame(minWidth: 26, minHeight: 26)
                .background(Circle().fill(PicnicColor.lime))
            Text(text)
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }
}
