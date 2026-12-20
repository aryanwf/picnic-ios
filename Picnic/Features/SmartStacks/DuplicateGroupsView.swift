import SwiftData
import SwiftUI

/// Near-duplicate groups found by the analysis engine. Each group opens Best Shot.
struct DuplicateGroupsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    @State private var groups: [DuplicateGroupSummary]?
    @State private var reloadToken = 0

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.md) {
                header
                if let groups {
                    if groups.isEmpty {
                        emptyState
                    } else {
                        ForEach(groups) { group in
                            NavigationLink {
                                BestShotView(groupID: group.id, assetIDs: group.assetIDs)
                            } label: {
                                DuplicateGroupRow(group: group)
                            }
                            .buttonStyle(SmartTilePressStyle())
                        }
                    }
                } else {
                    ProgressView()
                        .tint(PicnicColor.lime)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Spacing.xl)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("Near-duplicates")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(monitor.dataRevision)-\(reloadToken)") {
            let container = modelContext.container
            let loaded = await SmartStacksLoader.loadDuplicateGroups(container: container)
            withPicnicAnimation(Motion.smooth) { groups = loaded }
        }
        .onAppear { reloadToken &+= 1 }
        .onChange(of: appState.activeDeck) { _, deck in
            if deck == nil { reloadToken &+= 1 }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Near-duplicates")
                .picnicDisplay(40)
            if let groups, !groups.isEmpty {
                let bytes = groups.reduce(Int64(0)) { $0 + $1.extraBytes }
                let extras = groups.flatMap(\.extraIDs)
                Text("\(groups.count.formatted()) groups · keep the best, free about \(ByteFormatter.string(bytes))")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
                Button {
                    Haptics.impact(.medium)
                    appState.openDeck(.assets(kind: .smartStack, title: "Near-duplicates", ref: SmartStackCard.nearDuplicates.deckRef, assetIDs: extras))
                } label: {
                    Label("Swipe the \(extras.count.formatted()) extras", systemImage: "rectangle.stack")
                }
                .buttonStyle(.picnicSecondary(fullWidth: false))
                .padding(.top, Spacing.xxs)
            }
        }
        .padding(.bottom, Spacing.xs)
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: "square.on.square")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(PicnicColor.lime)
            Text(monitor.isWorking ? "Still looking for look-alikes…" : "No near-duplicates left")
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.textPrimary)
            Text("Shots taken moments apart that look alike show up here.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.xl)
    }
}

private struct DuplicateGroupRow: View {
    let group: DuplicateGroupSummary

    private var visible: [String] {
        var ids = group.assetIDs
        if let best = group.bestID, let index = ids.firstIndex(of: best) {
            ids.remove(at: index)
            ids.insert(best, at: 0)
        }
        return Array(ids.prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(visible, id: \.self) { id in
                    SmartThumbnail(
                        assetID: id,
                        cornerRadius: Radius.sm,
                        side: 120,
                        showsSize: !(id == visible.last && group.assetIDs.count > visible.count)
                    )
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .overlay(alignment: .topLeading) {
                            if id == group.bestID {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(PicnicColor.onLime)
                                    .padding(5)
                                    .background(Circle().fill(PicnicColor.lime))
                                    .padding(5)
                            }
                        }
                        .overlay {
                            if id == visible.last, group.assetIDs.count > visible.count {
                                ZStack {
                                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(.black.opacity(0.5))
                                    Text("+\(group.assetIDs.count - visible.count + 1)")
                                        .font(PicnicFont.number(17))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                }
            }
            HStack {
                Text("\(group.assetIDs.count) shots")
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                if let date = group.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
                Spacer()
                Text("Saves \(ByteFormatter.string(group.extraBytes))")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.lime)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .glassCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.assetIDs.count) similar shots, saves \(ByteFormatter.string(group.extraBytes))")
    }
}
