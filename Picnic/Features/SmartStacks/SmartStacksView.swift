import SwiftData
import SwiftUI

/// Auto-built cleanup decks (spec N1): near-duplicates, blurry, old screenshots, documents, pocket shots,
/// giant videos and Live Photo bursts, each with its count and potential savings.
/// Push it inside a `NavigationStack` (near-duplicates pushes the group list and Best Shot).
struct SmartStacksView: View {
    @Environment(AppState.self) private var appState
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext

    @State private var snapshot: SmartStacksSnapshot?
    @State private var reloadToken = 0

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }

    private let columns = [
        GridItem(.flexible(), spacing: Spacing.sm),
        GridItem(.flexible(), spacing: Spacing.sm)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                header
                AnalysisProgressCard()
                LazyVGrid(columns: columns, spacing: Spacing.sm) {
                    ForEach(SmartStackCard.allCases) { card in
                        cardLink(card)
                    }
                }
                Text("Everything is analyzed on your iPhone. Nothing is deleted until you empty the Archive.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                    .padding(.top, Spacing.xs)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Smart Stacks")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(monitor.dataRevision)-\(photos.changeToken)-\(reloadToken)") {
            await reload()
        }
        .onChange(of: appState.activeDeck) { _, deck in
            if deck == nil { reloadToken &+= 1 }
        }
        .refreshable { await reload() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Smart Stacks")
                .picnicDisplay(44)
            if let snapshot {
                let total = SmartStackCard.allCases.reduce(Int64(0)) { $0 + snapshot.summary($1).bytes }
                Text(total > 0 ? "Up to \(ByteFormatter.string(total)) to free" : "Nothing to clean up yet")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .contentTransition(.numericText())
            } else {
                Text("Sorting through your library…")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func cardLink(_ card: SmartStackCard) -> some View {
        let summary = snapshot?.summary(card)
        if card == .nearDuplicates {
            NavigationLink {
                DuplicateGroupsView()
            } label: {
                SmartStackTile(card: card, summary: summary, isLoading: snapshot == nil, analyzing: monitor.isWorking)
            }
            .buttonStyle(SmartTilePressStyle())
            .disabled((summary?.groupCount ?? 0) == 0)
        } else {
            Button {
                open(card)
            } label: {
                SmartStackTile(card: card, summary: summary, isLoading: snapshot == nil, analyzing: monitor.isWorking)
            }
            .buttonStyle(SmartTilePressStyle())
            .disabled((summary?.count ?? 0) == 0)
        }
    }

    private func open(_ card: SmartStackCard) {
        guard let summary = snapshot?.summary(card), summary.count > 0 else { return }
        Haptics.impact(.medium)
        appState.openDeck(.assets(kind: .smartStack, title: card.title, ref: card.deckRef, assetIDs: summary.assetIDs))
    }

    private func reload() async {
        let container = modelContext.container
        let loaded = await SmartStacksLoader.load(container: container)
        withPicnicAnimation(Motion.smooth) {
            snapshot = loaded
        }
    }
}

/// One hub card: icon, stacked-polaroid preview, title, count and savings.
struct SmartStackTile: View {
    let card: SmartStackCard
    let summary: SmartStackSummary?
    var isLoading: Bool = false
    var analyzing: Bool = false

    private var count: Int {
        guard let summary else { return 0 }
        return card == .nearDuplicates ? summary.groupCount : summary.count
    }

    private var countText: String {
        if isLoading { return "…" }
        switch card {
        case .nearDuplicates: return count == 1 ? "1 group" : "\(count.formatted()) groups"
        case .hugeVideos: return count == 1 ? "1 video" : "\(count.formatted()) videos"
        default: return count == 1 ? "1 photo" : "\(count.formatted()) photos"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .top) {
                ZStack {
                    Circle().fill(card.tint.opacity(0.18))
                    Image(systemName: card.systemImage)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(card.tint)
                }
                .frame(width: 38, height: 38)
                Spacer(minLength: 0)
                SmartPolaroidStack(assetIDs: Array((summary?.assetIDs ?? []).prefix(3)))
                    .frame(width: 58, height: 48)
            }

            Spacer(minLength: 0)

            Text(card.title)
                .font(PicnicFont.display(22))
                .foregroundStyle(PicnicColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(countText)
                    .font(PicnicFont.number(15))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .contentTransition(.numericText())
                Text(detailText)
                    .font(PicnicFont.caption)
                    .foregroundStyle(count > 0 ? PicnicColor.lime : PicnicColor.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading)
        .glassCard(cornerRadius: Radius.card, padding: Spacing.md)
        .opacity(!isLoading && count == 0 ? 0.6 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.title), \(countText), \(detailText)")
    }

    private var detailText: String {
        guard let summary, !isLoading else { return card.subtitle }
        if summary.count == 0 {
            if card.needsAnalysis && analyzing { return "Still looking…" }
            return "All clear"
        }
        return summary.bytes > 0 ? "≈ \(ByteFormatter.string(summary.bytes))" : card.subtitle
    }
}

/// Three slightly rotated thumbnails, like a little pile of polaroids.
struct SmartPolaroidStack: View {
    let assetIDs: [String]

    var body: some View {
        ZStack {
            ForEach(Array(assetIDs.enumerated().reversed()), id: \.element) { index, id in
                SmartThumbnail(assetID: id, cornerRadius: 6, side: 80)
                    .frame(width: 36, height: 44)
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PicnicColor.offWhite))
                    .rotationEffect(.degrees(Double(index) * 9 - 9))
                    .offset(x: CGFloat(index) * 8 - 8)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            }
        }
    }
}

struct SmartTilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.resolve(Motion.snappy), value: configuration.isPressed)
    }
}

#Preview {
    NavigationStack { SmartStacksView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
