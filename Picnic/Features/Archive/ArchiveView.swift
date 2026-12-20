import SwiftData
import SwiftUI

/// Archive bin (spec §6.6). Presented as a sheet through `appState.showArchive()`.
/// Stub: shows the archived count and size.
/// TODO(archive): thumbnail grid, restore, multi-select, and "Delete all" through `PhotoLibraryService.deleteAssets` + `CleanupEvent`.
struct ArchiveView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw == "archived" })
    private var archived: [AssetRecord]

    private var totalBytes: Int64 {
        archived.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                BigNumberHeader(value: "\(archived.count)", label: "Archived", alignment: .center)
                Text(ByteFormatter.string(totalBytes))
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textSecondary)
                Text("Deleted items stay in Recently Deleted for 30 days.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .picnicBackground()
            .navigationTitle("Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    ArchiveView()
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
