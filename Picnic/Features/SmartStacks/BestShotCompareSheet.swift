import SwiftUI

/// Hook for the side-by-side Compare screen (Features/Compare). Best Shot only shows its "Compare"
/// button when `isAvailable` is true.
struct BestShotCompareSheet: View {
    static let isAvailable = false

    let assetIDs: [String]
    let onDone: () -> Void

    var body: some View {
        EmptyView()
    }
}
