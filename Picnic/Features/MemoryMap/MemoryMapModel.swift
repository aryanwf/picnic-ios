import Foundation
import MapKit
import Observation
import Photos
import SwiftData

/// Loads located photos, clusters them for the current map region, and detects and names trips.
@MainActor
@Observable
final class MemoryMapModel {
    private(set) var photos: [GeoPhoto] = []
    private(set) var clusters: [PhotoCluster] = []
    private(set) var home: GeoPoint?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var isNamingTrips = false
    /// Assets already kept/archived, for the lime "conquered" pins.
    private(set) var decidedIDs: Set<String> = []

    @ObservationIgnored private var region: MKCoordinateRegion?
    @ObservationIgnored private var namingTask: Task<Void, Never>?

    var initialRegion: MKCoordinateRegion? {
        PhotoClusterer.region(fitting: photos.map(\.point))
    }

    func load(photoLibrary: PhotoLibraryService, context: ModelContext, force: Bool = false) async {
        guard photoLibrary.authorization.canRead else { return }
        guard force || !hasLoaded, !isLoading else { return }
        isLoading = true
        namingTask?.cancel()
        defer {
            isLoading = false
            hasLoaded = true
        }

        let located: [GeoPhoto] = await Task.detached(priority: .userInitiated) {
            var result: [GeoPhoto] = []
            photoLibrary.fetchAllAssets(ascending: true).enumerateObjects { asset, _, _ in
                guard let location = asset.location else { return }
                let c = location.coordinate
                guard CLLocationCoordinate2DIsValid(c), !(c.latitude == 0 && c.longitude == 0) else { return }
                result.append(GeoPhoto(
                    id: asset.localIdentifier,
                    latitude: c.latitude,
                    longitude: c.longitude,
                    date: asset.creationDate,
                    mediaType: asset.mediaType.rawValue
                ))
            }
            return result
        }.value

        photos = located
        decidedIDs = context.decidedAssetIDs()
        recluster()

        let detection: (GeoPoint?, [DetectedTrip]) = await Task.detached(priority: .utility) {
            guard let home = TripDetector.homeLocation(of: located) else { return (nil, []) }
            return (home, TripDetector.detectTrips(in: located, home: home))
        }.value

        home = detection.0
        let trips = TripStore.save(detection.1, home: detection.0, photos: located, context: context)
        nameTrips(trips, context: context)
    }

    func refreshDecisions(context: ModelContext) {
        decidedIDs = context.decidedAssetIDs()
    }

    func updateRegion(_ newRegion: MKCoordinateRegion) {
        region = newRegion
        recluster()
    }

    var currentSpan: MKCoordinateSpan? { region?.span }

    func isConquered(_ cluster: PhotoCluster) -> Bool {
        !cluster.assetIDs.isEmpty && cluster.assetIDs.allSatisfy { decidedIDs.contains($0) }
    }

    private func recluster() {
        clusters = PhotoClusterer.clusters(for: photos, region: region)
    }

    /// Reverse geocodes trips that still have a placeholder title, one at a time.
    private func nameTrips(_ trips: [Trip], context: ModelContext) {
        namingTask?.cancel()
        let pending = trips.filter { TripDetector.isPlaceholderTitle($0.title) }
        guard !pending.isEmpty else { return }
        isNamingTrips = true
        namingTask = Task { [weak self] in
            for trip in pending {
                if Task.isCancelled { break }
                let center = GeoPoint(latitude: trip.centerLat, longitude: trip.centerLon)
                let start = trip.startDate
                if let place = await TripPlaceNamer.shared.name(for: center), !Task.isCancelled, trip.modelContext != nil {
                    trip.title = TripDetector.title(place: place, date: start)
                    try? context.save()
                }
            }
            self?.isNamingTrips = false
        }
    }

    func cancel() {
        namingTask?.cancel()
        namingTask = nil
        isNamingTrips = false
    }
}
