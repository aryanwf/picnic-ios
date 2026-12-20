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
    @State private var availability: (ids: [String], available: Set<String>)?

    private var basket: DayBasket? {
        baskets.first { Calendar.current.isDateInToday($0.day) }
    }

    private func available(for basket: DayBasket) -> Set<String>? {
        availability.flatMap { $0.ids == basket.assetIDs ? $0.available : nil }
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
                    let available = available(for: basket)
                    let progress = BasketProgress(basket: basket, available: available, records: decidedRecords)
                    HStack {
                        BigNumberHeader(value: "\(progress.done)/\(progress.total)", label: "Sorted", size: 40)
                        Spacer(minLength: Spacing.sm)
                        if !progress.isFinished {
                            Button {
                                appState.openDeck(BasketService.deck(for: basket, progress: progress))
                            } label: {
                                Label(progress.done == 0 ? "Start" : "Continue", systemImage: "play.fill")
                            }
                            .buttonStyle(.picnicPrimary(fullWidth: false))
                            .layoutPriority(1)
                        }
                    }

                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(uniqued(basket.assetIDs), id: \.self) { id in
                            BasketCell(
                                assetID: id,
                                decision: decisionMap[id],
                                isGone: available.map { !$0.contains(id) } ?? false
                            )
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
        .task(id: "\(photos.changeToken)|\(basket?.assetIDs.joined(separator: ",") ?? "")") {
            guard let basket, photos.authorization.canRead else { return }
            let ids = basket.assetIDs
            let loaded = await BasketService.loadAvailableIDs(in: basket, photos: photos)
            availability = (ids, loaded)
        }
    }

    private func uniqued(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

private struct BasketCell: View {
    let assetID: String
    let decision: Decision?
    /// No longer in the library (deleted or emptied from the Archive).
    var isGone: Bool = false

    private var badge: (symbol: String, color: Color)? {
        if isGone { return ("trash.fill", PicnicColor.archive) }
        guard let decision, decision != .undecided else { return nil }
        return (symbol(for: decision), color(for: decision))
    }

    var body: some View {
        TabAssetThumbnail(assetID: assetID, cornerRadius: Radius.sm)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if badge != nil {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(badge.color))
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
