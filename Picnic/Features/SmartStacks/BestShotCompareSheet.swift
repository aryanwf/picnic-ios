import SwiftUI

/// Presents the side-by-side Compare screen (Features/Compare) for a Best Shot group.
struct BestShotCompareSheet: View {
    static let isAvailable = true

    let assetIDs: [String]
    var bestAssetID: String?
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            CompareView(assetIDs: assetIDs, bestAssetID: bestAssetID, onDone: onDone)
        }
    }
}
