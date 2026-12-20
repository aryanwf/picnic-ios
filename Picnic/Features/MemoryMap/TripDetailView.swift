import MapKit
import SwiftData
import SwiftUI

/// One trip: a map snippet, its photos, and the "Swipe this trip" deck.
struct TripDetailView: View {
    let trip: Trip

    @Environment(AppState.self) private var appState

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 4)]

    var body: some View {
        let ids = trip.sortedAssetIDs
        let undecided = trip.undecidedAssetIDs.count

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(trip.title)
                        .picnicDisplay(40)
                    Text(trip.dateRangeText)
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                }

                Map(initialPosition: .region(MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: trip.centerLat, longitude: trip.centerLon),
                    span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6)
                ))) {
                    Marker(trip.title, systemImage: "airplane", coordinate: CLLocationCoordinate2D(latitude: trip.centerLat, longitude: trip.centerLon))
                        .tint(PicnicColor.violet)
                }
                .mapStyle(.standard(emphasis: .muted))
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .allowsHitTesting(false)

                HStack(spacing: Spacing.lg) {
                    BigNumberHeader(value: "\(ids.count)", label: "Photos", size: 36)
                    BigNumberHeader(value: "\(undecided)", label: "To sort", size: 36, accent: undecided == 0 ? PicnicColor.lime : PicnicColor.textPrimary)
                }

                Button {
                    Haptics.impact(.medium)
                    appState.openDeck(trip.deck)
                } label: {
                    Label(undecided == 0 ? "Swipe this trip again" : "Swipe this trip", systemImage: "hand.draw")
                }
                .buttonStyle(.picnicPrimary)

                HStack(spacing: Spacing.sm) {
                    NavigationLink {
                        RewindPlayerView(assetIDs: ids, title: trip.title)
                    } label: {
                        Label("Rewind", systemImage: "play.rectangle")
                    }
                    NavigationLink {
                        KeepsakeEditorView(assetIDs: ids)
                    } label: {
                        Label("Keepsake", systemImage: "photo.artframe")
                    }
                }
                .buttonStyle(.picnicSecondary)

                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(ids, id: \.self) { id in
                        CreativeThumbnail(assetID: id, cornerRadius: 6, pointSize: 110)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xl)
        }
        .picnicBackground()
        .navigationTitle(trip.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
