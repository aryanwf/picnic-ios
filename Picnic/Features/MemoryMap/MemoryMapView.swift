import MapKit
import SwiftData
import SwiftUI

/// Memory Map (spec N4): photo clusters on a map, a Trips list, and trip decks.
struct MemoryMapView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case map, trips
        var id: String { rawValue }
        var title: String { self == .map ? "Map" : "Trips" }
    }

    @Environment(PhotoLibraryService.self) private var photos
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Trip.startDate, order: .reverse) private var trips: [Trip]

    @State private var model = MemoryMapModel()
    @State private var mode: Mode = .map
    @State private var position: MapCameraPosition = .automatic
    @State private var selected: PhotoCluster?
    @State private var didSetInitialCamera = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.sm)

            switch mode {
            case .map:
                mapContent
            case .trips:
                tripsContent
            }
        }
        .picnicBackground()
        .navigationTitle("Memory Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.isLoading || model.isNamingTrips {
                    ProgressView()
                } else {
                    Button {
                        Task { await model.load(photoLibrary: photos, context: modelContext, force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Find trips again")
                }
            }
        }
        .task {
            await model.load(photoLibrary: photos, context: modelContext)
            setInitialCamera()
        }
        .onChange(of: appState.activeDeck) { _, deck in
            if deck == nil {
                model.refreshDecisions(context: modelContext)
            }
        }
        .onDisappear { model.cancel() }
    }

    // MARK: Map

    @ViewBuilder
    private var mapContent: some View {
        if !photos.authorization.canRead {
            FeaturePlaceholder(title: "No photo access", systemImage: "lock", message: "Allow photo access in Settings to see where your memories were made.")
        } else if model.hasLoaded && model.photos.isEmpty {
            FeaturePlaceholder(title: "No places yet", systemImage: "mappin.slash", message: "None of your photos have a location. Turn on Location for the Camera to fill your map.")
        } else {
            ZStack(alignment: .bottom) {
                map
                if let selected {
                    ClusterCard(
                        cluster: selected,
                        conquered: model.isConquered(selected),
                        onSwipe: { swipe(selected) },
                        onZoom: { zoom(into: selected) },
                        onClose: { withPicnicAnimation { self.selected = nil } }
                    )
                    .padding(.horizontal, Spacing.screen)
                    .padding(.bottom, Spacing.md)
                    .picnicTransition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private var map: some View {
        Map(position: $position) {
            ForEach(model.clusters) { cluster in
                Annotation(cluster.label, coordinate: cluster.coordinate, anchor: .center) {
                    ClusterPin(
                        cluster: cluster,
                        conquered: model.isConquered(cluster),
                        isSelected: selected?.id == cluster.id
                    )
                    .onTapGesture { select(cluster) }
                }
            }
            if let home = model.home {
                Annotation("Home", coordinate: home.coordinate, anchor: .center) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(PicnicColor.lime))
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 1))
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .annotationTitles(.hidden)
        .mapControls {
            MapCompassButton()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            model.updateRegion(context.region)
            if let current = selected, !model.clusters.contains(where: { $0.id == current.id }) {
                selected = nil
            }
        }
    }

    private func setInitialCamera() {
        guard !didSetInitialCamera, let region = model.initialRegion else { return }
        didSetInitialCamera = true
        position = .region(region)
        model.updateRegion(region)
    }

    private func select(_ cluster: PhotoCluster) {
        Haptics.selection()
        withPicnicAnimation(Motion.card) {
            selected = selected?.id == cluster.id ? nil : cluster
        }
    }

    private func zoom(into cluster: PhotoCluster) {
        let span = model.currentSpan ?? MKCoordinateSpan(latitudeDelta: 2, longitudeDelta: 2)
        let newSpan = MKCoordinateSpan(
            latitudeDelta: max(span.latitudeDelta / 4, 0.002),
            longitudeDelta: max(span.longitudeDelta / 4, 0.002)
        )
        withPicnicAnimation(Motion.smooth) {
            selected = nil
            position = .region(MKCoordinateRegion(center: cluster.coordinate, span: newSpan))
        }
    }

    private func swipe(_ cluster: PhotoCluster) {
        let remaining = cluster.assetIDs.filter { !model.decidedIDs.contains($0) }
        let ids = remaining.isEmpty ? cluster.assetIDs : remaining
        Haptics.impact(.medium)
        appState.openDeck(.assets(kind: .custom, title: "Map pick", ref: "map:\(cluster.id)", assetIDs: ids))
    }

    // MARK: Trips

    @ViewBuilder
    private var tripsContent: some View {
        if trips.isEmpty {
            if model.isLoading {
                ProgressView("Looking for trips…")
                    .tint(PicnicColor.lime)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FeaturePlaceholder(
                    title: "No trips yet",
                    systemImage: "airplane",
                    message: "Trips show up when you take photos far from home over a few days."
                )
            }
        } else {
            ScrollView {
                LazyVStack(spacing: Spacing.sm) {
                    HStack {
                        Text("\(trips.count) trips")
                            .picnicLabel()
                        Spacer()
                        Text("\(trips.filter(\.isConquered).count) conquered")
                            .picnicLabel()
                    }
                    .padding(.horizontal, Spacing.xxs)
                    ForEach(trips) { trip in
                        NavigationLink {
                            TripDetailView(trip: trip)
                        } label: {
                            TripRow(trip: trip) {
                                appState.openDeck(trip.deck)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.bottom, Spacing.xl)
            }
        }
    }
}

// MARK: - Pins & cards

private struct ClusterPin: View {
    let cluster: PhotoCluster
    let conquered: Bool
    let isSelected: Bool

    private var size: CGFloat {
        let base: CGFloat = 40
        let extra = min(CGFloat(log2(Double(max(cluster.count, 1)))) * 4, 24)
        return base + extra
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            CreativeThumbnail(assetID: cluster.coverID, cornerRadius: size * 0.3, pointSize: size)
                .frame(width: size, height: size)
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .strokeBorder(conquered ? PicnicColor.lime : Color.white, lineWidth: isSelected ? 3 : 2)
                }
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            if cluster.count > 1 {
                Text(cluster.count > 999 ? "999+" : "\(cluster.count)")
                    .font(PicnicFont.ui(11, weight: .bold, relativeTo: .caption2))
                    .monospacedDigit()
                    .foregroundStyle(conquered ? PicnicColor.onLime : Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(conquered ? PicnicColor.lime : PicnicColor.violet))
                    .offset(x: 8, y: -8)
            }
        }
        .scaleEffect(isSelected ? 1.15 : 1)
        .picnicAnimation(Motion.bouncy, value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(cluster.count) photos\(conquered ? ", all sorted" : "")")
        .accessibilityAddTraits(.isButton)
    }
}

private struct ClusterCard: View {
    let cluster: PhotoCluster
    let conquered: Bool
    let onSwipe: () -> Void
    let onZoom: () -> Void
    let onClose: () -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text(cluster.label)
                        .font(PicnicFont.displaySmall)
                        .foregroundStyle(PicnicColor.textPrimary)
                    if conquered {
                        Label("Conquered", systemImage: "flag.checkered")
                            .font(PicnicFont.caption)
                            .foregroundStyle(PicnicColor.lime)
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.picnicIcon(tint: PicnicColor.textSecondary, size: 32))
                    .accessibilityLabel("Close")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.xs) {
                        ForEach(cluster.assetIDs.prefix(12), id: \.self) { id in
                            CreativeThumbnail(assetID: id, pointSize: 56)
                                .frame(width: 56, height: 56)
                        }
                    }
                }
                HStack(spacing: Spacing.sm) {
                    Button(action: onSwipe) {
                        Label("Swipe these", systemImage: "hand.draw")
                    }
                    .buttonStyle(.picnicPrimary)
                    if cluster.count > 1 {
                        Button(action: onZoom) {
                            Label("Zoom", systemImage: "plus.magnifyingglass")
                        }
                        .buttonStyle(.picnicSecondary(fullWidth: false))
                    }
                }
            }
        }
    }
}

struct TripRow: View {
    let trip: Trip
    let onSwipe: () -> Void

    var body: some View {
        HStack(spacing: Spacing.md) {
            ZStack {
                let ids = Array(trip.sortedAssetIDs.prefix(3))
                ForEach(Array(ids.enumerated().reversed()), id: \.element) { index, id in
                    CreativeThumbnail(assetID: id, cornerRadius: 10, pointSize: 72)
                        .frame(width: 64, height: 64)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5))
                        .rotationEffect(.degrees(Double(index) * 6 - 6))
                        .offset(x: CGFloat(index) * 4)
                }
            }
            .frame(width: 80, height: 76)

            VStack(alignment: .leading, spacing: 4) {
                Text(trip.title)
                    .font(PicnicFont.display(24, relativeTo: .title3))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .lineLimit(2)
                Text(trip.dateRangeText)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
                HStack(spacing: 6) {
                    Text("\(trip.assets.count) photos")
                    if trip.isConquered {
                        Label("Conquered", systemImage: "flag.checkered")
                            .foregroundStyle(PicnicColor.lime)
                    } else {
                        Text("· \(trip.undecidedAssetIDs.count) to sort")
                    }
                }
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textSecondary)
            }
            Spacer(minLength: 0)
            Button(action: onSwipe) {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.lime, size: 44, filled: true))
            .accessibilityLabel("Swipe this trip")
        }
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
        .contentShape(Rectangle())
    }
}

#Preview {
    NavigationStack { MemoryMapView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
