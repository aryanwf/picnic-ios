import SwiftData
import SwiftUI

/// Today's Picnic Basket (spec N5): what's inside, what's sorted, and a Start button.
struct BasketView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DayBasket.day, order: .reverse) private var baskets: [DayBasket]
    @Query(filter: #Predicate<AssetRecord> { $0.decisionRaw != "undecided" }) private var decidedRecords: [AssetRecord]

    @State private var isBuilding = false

    private var basket: DayBasket? {
        baskets.first { Calendar.current.isDateInToday($0.day) }
    }

    private var decisions: [String: Decision] {
        Dictionary(decidedRecords.map { ($0.assetID, $0.decision) }, uniquingKeysWith: { first, _ in first })
    }

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]

    var body: some View {
        let decisionMap = decisions
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                        .picnicLabel()
                    Text("A little of everything")
                        .picnicDisplay(40, italic: true)
                    Text("Memories from this day, a random month, a few screenshots and some surprises. A new basket every morning.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                }

                if let basket {
                    let sortedCount = basket.assetIDs.filter { decisionMap[$0] != nil }.count
                    HStack {
                        BigNumberHeader(value: "\(sortedCount)/\(basket.assetIDs.count)", label: "Sorted", size: 40)
                        Spacer()
                        Button {
                            appState.openDeck(BasketService.deck(for: basket, decided: Set(decisionMap.keys)))
                        } label: {
                            Label(sortedCount == 0 ? "Start" : "Continue", systemImage: "play.fill")
                        }
                        .buttonStyle(.picnicPrimary(fullWidth: false))
                    }

                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(basket.assetIDs, id: \.self) { id in
                            BasketCell(assetID: id, decision: decisionMap[id])
                        }
                    }
                } else if isBuilding {
                    ProgressView("Packing your basket...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, Spacing.xl)
                } else {
                    FeaturePlaceholder(title: "No basket yet", systemImage: "basket", message: photos.authorization.canRead
                        ? "Your library looks empty. Take a few photos and come back."
                        : "Allow photo access to pack your daily basket.")
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Picnic Basket")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard basket == nil, !isBuilding else { return }
            isBuilding = true
            _ = await BasketService.ensureTodaysBasket(context: modelContext, photos: photos)
            isBuilding = false
        }
    }
}

private struct BasketCell: View {
    let assetID: String
    let decision: Decision?

    var body: some View {
        TabAssetThumbnail(assetID: assetID, cornerRadius: Radius.sm)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if decision != nil {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let decision {
                    Image(systemName: symbol(for: decision))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(color(for: decision)))
                        .padding(6)
                }
            }
    }

    private func symbol(for decision: Decision) -> String {
        switch decision {
        case .kept: return "heart.fill"
        case .archived: return "archivebox.fill"
        case .later: return "clock.fill"
        case .undecided: return "circle"
        }
    }

    private func color(for decision: Decision) -> Color {
        switch decision {
        case .kept: return PicnicColor.keep
        case .archived: return PicnicColor.archive
        case .later: return PicnicColor.lavender
        case .undecided: return PicnicColor.stroke
        }
    }
}

#Preview {
    NavigationStack { BasketView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
