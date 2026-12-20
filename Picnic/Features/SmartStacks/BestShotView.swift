import Photos
import SwiftData
import SwiftUI

/// Best Shot (spec N2): ranks a group of similar photos by sharpness, face quality and aesthetics,
/// crowns the suggested keeper and offers "Keep best, archive rest" (button or swipe up on the photo).
struct BestShotView: View {
    /// The `SimilarGroup` to resolve, if the shots came from one.
    let groupID: UUID?
    let assetIDs: [String]
    var onDone: (() -> Void)? = nil

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    @State private var shots: [RankedShot] = []
    @State private var selectedID: String?
    @State private var dragOffset: CGFloat = 0
    @State private var isCommitting = false
    @State private var isComparePresented = false

    private var suggestedID: String? { shots.first?.id }
    private var selected: RankedShot? { shots.first { $0.id == selectedID } ?? shots.first }
    private var archiveCount: Int { max(0, shots.count - 1) }
    private var freedBytes: Int64 {
        shots.filter { $0.id != selected?.id }.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                header
                if let selected {
                    hero(selected)
                    strip
                    metrics(selected)
                    actions
                } else {
                    ProgressView()
                        .tint(PicnicColor.lime)
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .scrollDisabled(dragOffset != 0)
        .picnicBackground()
        .navigationTitle("Best Shot")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: assetIDs) { load() }
        .sheet(isPresented: $isComparePresented) {
            BestShotCompareSheet(assetIDs: shots.map(\.id), bestAssetID: suggestedID) {
                isComparePresented = false
                afterCompare()
            }
            .environment(photos)
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "sparkles")
                    .foregroundStyle(PicnicColor.lime)
                Text("Best Shot")
                    .picnicLabel()
            }
            Text(shots.isEmpty ? "Similar shots" : "\(shots.count) similar shots")
                .picnicDisplay(38)
            if archiveCount > 0 {
                Text("Keep one, free \(ByteFormatter.string(freedBytes)).")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .contentTransition(.numericText())
            }
        }
    }

    private func hero(_ shot: RankedShot) -> some View {
        ReduceMotionReader { reduced in
            SmartThumbnail(assetID: shot.id, cornerRadius: Radius.photoCard, side: 520)
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topLeading) {
                    crownBadge(isSuggested: shot.id == suggestedID)
                        .padding(Spacing.sm)
                }
                .overlay(alignment: .topTrailing) {
                    if showFileSizes {
                        let size = AssetSizeProvider.shared.size(for: shot.id)
                        SizePill(text: size?.text ?? (shot.byteSize > 0 ? ByteFormatter.string(shot.byteSize) : nil), hint: size?.hint)
                            .padding(Spacing.sm)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 4) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 14, weight: .bold))
                        Text("Swipe up to keep this one")
                            .font(PicnicFont.caption)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.vertical, Spacing.xs)
                    .padding(.horizontal, Spacing.sm)
                    .glassCapsule()
                    .padding(.bottom, Spacing.md)
                    .opacity(archiveCount > 0 ? 1 : 0)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.photoCard, style: .continuous)
                        .strokeBorder(PicnicColor.lime.opacity(min(1, Double(-dragOffset) / 140)), lineWidth: 3)
                }
                .offset(y: reduced ? 0 : min(0, dragOffset))
                .rotation3DEffect(.degrees(reduced ? 0 : Double(min(0, dragOffset)) / 20), axis: (x: 1, y: 0, z: 0))
                .gesture(swipeUp)
                .id(shot.id)
                .picnicTransition(.opacity.combined(with: .scale(scale: 0.97)))
                .accessibilityElement()
                .accessibilityLabel(shot.id == suggestedID ? "Suggested best shot" : "Selected shot")
                .accessibilityAction(named: "Keep this one, archive the rest") { commit() }
        }
    }

    private func crownBadge(isSuggested: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isSuggested ? "crown.fill" : "hand.tap.fill")
            Text(isSuggested ? "Best shot" : "Your pick")
        }
        .font(PicnicFont.ui(13, weight: .semibold, relativeTo: .caption))
        .foregroundStyle(isSuggested ? PicnicColor.onLime : PicnicColor.textPrimary)
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
        .background {
            if isSuggested {
                Capsule(style: .continuous).fill(PicnicColor.lime)
            }
        }
        .modifier(OptionalGlassCapsule(enabled: !isSuggested))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                    Button {
                        Haptics.selection()
                        withPicnicAnimation(Motion.snappy) { selectedID = shot.id }
                    } label: {
                        VStack(spacing: 6) {
                            SmartThumbnail(assetID: shot.id, cornerRadius: Radius.sm, side: 100)
                                .frame(width: 68, height: 90)
                                .overlay {
                                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                        .strokeBorder(shot.id == selected?.id ? PicnicColor.lime : Color.clear, lineWidth: 2.5)
                                }
                                .overlay(alignment: .topTrailing) {
                                    if index == 0 {
                                        Image(systemName: "crown.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(PicnicColor.onLime)
                                            .padding(4)
                                            .background(Circle().fill(PicnicColor.lime))
                                            .offset(x: 5, y: -5)
                                    }
                                }
                            Text("\(Int((shot.score * 100).rounded()))")
                                .font(PicnicFont.number(13))
                                .foregroundStyle(shot.id == selected?.id ? PicnicColor.lime : PicnicColor.textSecondary)
                            AssetSizeCaption(assetID: shot.id, style: .plain)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shot \(index + 1), score \(Int((shot.score * 100).rounded()))")
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
    }

    private func metrics(_ shot: RankedShot) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                MetricBar(title: "Sharpness", value: shot.sharpness, systemImage: "camera.aperture")
                MetricBar(
                    title: shot.faceCount > 0 ? "Faces (\(shot.faceCount))" : "Faces",
                    value: shot.faceCount > 0 ? shot.faceQuality : nil,
                    systemImage: "face.smiling",
                    placeholder: "No faces"
                )
                MetricBar(
                    title: "Aesthetics",
                    value: shot.aesthetics,
                    systemImage: "sparkles",
                    placeholder: "iOS 18+"
                )
            }
        }
    }

    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            Button {
                commit()
            } label: {
                Label(archiveCount > 0 ? "Keep best, archive \(archiveCount)" : "Keep this one", systemImage: "crown.fill")
            }
            .buttonStyle(.picnicPrimary)
            .disabled(isCommitting || shots.isEmpty)

            AdaptiveButtonRow(alignment: .center) {
                if BestShotCompareSheet.isAvailable && shots.count >= 2 {
                    Button {
                        isComparePresented = true
                    } label: {
                        Label("Compare", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.picnicSecondary)
                }
                if groupID != nil {
                    Button {
                        markNotDuplicates()
                    } label: {
                        Text("Not look-alikes")
                    }
                    .buttonStyle(.picnicSecondary)
                }
            }
            Text("Archived shots stay in Picnic's Archive until you empty it.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .multilineTextAlignment(.center)
        }
    }

    private var swipeUp: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard archiveCount > 0 else { return }
                let crossed = dragOffset > -120 && value.translation.height <= -120
                dragOffset = value.translation.height
                if crossed { Haptics.threshold() }
            }
            .onEnded { value in
                let projected = value.predictedEndTranslation.height
                if archiveCount > 0, value.translation.height < -120 || projected < -320 {
                    commit()
                }
                withPicnicAnimation(Motion.card) { dragOffset = 0 }
            }
    }

    // MARK: Data

    private func load() {
        var ranked: [RankedShot] = []
        for id in assetIDs {
            guard let record = modelContext.assetRecord(id: id) else {
                ranked.append(RankedShot(id: id))
                continue
            }
            guard record.decision != .archived else { continue }
            ranked.append(RankedShot(record: record))
        }
        ranked.sort { $0.score > $1.score }
        shots = ranked
        if selectedID == nil || !ranked.contains(where: { $0.id == selectedID }) {
            selectedID = ranked.first?.id
        }
    }

    private func commit() {
        guard !isCommitting, let keeper = selected?.id else { return }
        isCommitting = true
        let ids = shots.map(\.id)
        let assets = photos.fetchAssets(withIDs: ids)
        for asset in assets {
            modelContext.setDecision(asset.localIdentifier == keeper ? .kept : .archived, for: asset)
        }
        resolveGroup(best: keeper)
        try? modelContext.save()
        Haptics.success()
        finish()
    }

    /// Compare saves its own decisions. If they settled the group, resolve it and leave.
    private func afterCompare() {
        load()
        let open = shots.filter { modelContext.assetRecord(id: $0.id)?.decision != .kept }
        if shots.count <= 1 || open.isEmpty {
            resolveGroup(best: shots.first(where: { modelContext.assetRecord(id: $0.id)?.decision == .kept })?.id)
            try? modelContext.save()
            finish()
        }
    }

    private func markNotDuplicates() {
        resolveGroup(best: nil)
        try? modelContext.save()
        Haptics.selection()
        finish()
    }

    private func resolveGroup(best: String?) {
        guard let groupID else { return }
        var descriptor = FetchDescriptor<SimilarGroup>(predicate: #Predicate<SimilarGroup> { $0.id == groupID })
        descriptor.fetchLimit = 1
        if let group = (try? modelContext.fetch(descriptor))?.first {
            group.resolved = true
            if let best { group.bestAssetID = best }
        }
    }

    private func finish() {
        if let onDone {
            onDone()
        } else {
            dismiss()
        }
    }
}

/// One shot's Best Shot scores.
struct RankedShot: Identifiable, Hashable {
    let id: String
    var score: Double = 0
    var sharpness: Double = 0
    var faceQuality: Double?
    var faceCount: Int = 0
    var aesthetics: Double?
    var byteSize: Int64 = 0

    init(id: String) {
        self.id = id
    }

    init(record: AssetRecord) {
        id = record.assetID
        score = BestShotScoring.score(
            blurScore: record.blurScore,
            faceQuality: record.faceQuality,
            faceCount: record.faceCount,
            aestheticScore: record.aestheticScore
        )
        sharpness = BestShotScoring.sharpness(record.blurScore)
        faceQuality = record.faceQuality
        faceCount = record.faceCount ?? 0
        aesthetics = BestShotScoring.aesthetics(record.aestheticScore)
        byteSize = record.byteSize
    }
}

private struct MetricBar: View {
    let title: String
    let value: Double?
    let systemImage: String
    var placeholder: String = "—"

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PicnicColor.lime)
                .frame(width: 20)
            Text(title)
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textPrimary)
                .frame(width: 104, alignment: .leading)
            if let value {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(PicnicColor.stroke)
                        Capsule().fill(PicnicColor.lime)
                            .frame(width: max(6, proxy.size.width * max(0, min(1, value))))
                    }
                }
                .frame(height: 6)
                Text("\(Int((value * 100).rounded()))")
                    .font(PicnicFont.number(13))
                    .foregroundStyle(PicnicColor.textSecondary)
                    .frame(width: 30, alignment: .trailing)
            } else {
                Text(placeholder)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
                Spacer()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OptionalGlassCapsule: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.glassCapsule()
        } else {
            content
        }
    }
}
