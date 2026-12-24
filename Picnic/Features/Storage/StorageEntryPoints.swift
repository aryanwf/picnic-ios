import SwiftUI

/// The Me tab's "Where your space goes" card. It shows the cached breakdown (total, a thin bar and the biggest
/// category) without measuring, and opens `StorageView`.
struct StorageMeCard: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos

    private var model: StorageBreakdownModel { StorageBreakdownModel.shared }

    var body: some View {
        let summary = model.summary
        Button {
            Haptics.selection()
            appState.isStorageShown = true
        } label: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(PicnicColor.lime)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(PicnicColor.lime.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Where your space goes")
                            .picnicLabel()
                        Text(summary.map { ByteFormatter.string($0.totalBytes) } ?? "See it by type")
                            .font(PicnicFont.display(28, relativeTo: .title2))
                            .monospacedDigit()
                            .foregroundStyle(PicnicColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(detail(summary))
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: Spacing.xs)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PicnicColor.textTertiary)
                }
                if let summary, summary.totalBytes > 0 {
                    StorageBar(summary: summary, height: 8)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(summary))
        .accessibilityHint("Opens the storage breakdown.")
        .accessibilityAddTraits(.isButton)
        .task(id: photos.authorization.canRead) {
            await model.loadCached(photos: photos)
        }
    }

    private func detail(_ summary: StorageSummary?) -> String {
        guard let summary, let top = summary.slices.first else {
            return "Live Photo motion, videos, photo formats and more"
        }
        return "\(top.category.title) is the biggest part, \(summary.percentText(of: top.bytes))"
    }

    private func accessibilityLabel(_ summary: StorageSummary?) -> String {
        guard let summary else { return "Where your space goes. See your library by type." }
        var text = "Where your space goes: \(ByteFormatter.spoken(summary.totalBytes))."
        if let top = summary.slices.first {
            text += " \(top.category.title) is the biggest part, \(summary.percentText(of: top.bytes).replacingOccurrences(of: "< 1%", with: "under 1 percent").replacingOccurrences(of: "%", with: " percent"))."
        }
        return text
    }
}

/// A one-line link under the Shrink hero to the full breakdown in Me.
struct StorageShrinkLink: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Button {
            Haptics.selection()
            appState.showStorage()
        } label: {
            Label("See where all your space goes", systemImage: "chart.bar.xaxis")
                .font(PicnicFont.footnote.weight(.semibold))
                .foregroundStyle(PicnicColor.lime)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the storage breakdown in the Me tab.")
        .padding(.bottom, Spacing.sm)
    }
}
