import CoreLocation
import Foundation
import MapKit

/// A photo or video with a location, read from PhotoKit.
struct GeoPhoto: Identifiable, Hashable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double
    let date: Date?
    let mediaType: Int

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// A plain coordinate pair that is easy to store and compare.
struct GeoPoint: Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Great-circle distance in meters (haversine).
    func distance(to other: GeoPoint) -> Double {
        let r = 6_371_000.0
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}

extension GeoPhoto {
    var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}

/// A group of nearby photos shown as one pin.
struct PhotoCluster: Identifiable, Hashable {
    let id: String
    let latitude: Double
    let longitude: Double
    /// Newest first.
    let assetIDs: [String]
    let coverID: String

    var count: Int { assetIDs.count }

    /// "1 photo" / "24 photos"
    var label: String { count == 1 ? "1 photo" : "\(count) photos" }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Grid-based clustering. The grid cell size follows the visible span (rounded to a power of two so
/// clusters stay stable while you pan or zoom slightly).
enum PhotoClusterer {
    /// Roughly how many grid cells fit across the visible width.
    static let cellsAcross: Double = 6
    /// Upper bound on pins, so dense libraries stay smooth.
    static let maxClusters = 160

    static func cellSize(forLongitudeSpan span: Double) -> Double {
        let raw = max(span / cellsAcross, 0.0005)
        return pow(2, (log2(raw)).rounded())
    }

    static func clusters(for photos: [GeoPhoto], region: MKCoordinateRegion?) -> [PhotoCluster] {
        guard !photos.isEmpty else { return [] }

        let span: Double
        var visible: [GeoPhoto] = photos
        if let region {
            span = region.span.longitudeDelta
            if region.span.longitudeDelta < 180, region.span.latitudeDelta < 90 {
                let latPad = region.span.latitudeDelta
                let lonPad = region.span.longitudeDelta
                let minLat = region.center.latitude - latPad
                let maxLat = region.center.latitude + latPad
                let minLon = region.center.longitude - lonPad
                let maxLon = region.center.longitude + lonPad
                visible = photos.filter {
                    $0.latitude >= minLat && $0.latitude <= maxLat && $0.longitude >= minLon && $0.longitude <= maxLon
                }
            }
        } else {
            let lons = photos.map(\.longitude)
            span = max((lons.max() ?? 0) - (lons.min() ?? 0), 1)
        }

        let cell = cellSize(forLongitudeSpan: span)
        var buckets: [String: [GeoPhoto]] = [:]
        for photo in visible {
            let key = "\(Int(floor(photo.latitude / cell))):\(Int(floor(photo.longitude / cell)))"
            buckets[key, default: []].append(photo)
        }

        var result: [PhotoCluster] = []
        result.reserveCapacity(buckets.count)
        for (key, members) in buckets {
            let sorted = members.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            let lat = members.reduce(0.0) { $0 + $1.latitude } / Double(members.count)
            let lon = members.reduce(0.0) { $0 + $1.longitude } / Double(members.count)
            result.append(PhotoCluster(
                id: "\(cell):\(key)",
                latitude: lat,
                longitude: lon,
                assetIDs: sorted.map(\.id),
                coverID: sorted.first?.id ?? ""
            ))
        }
        result.sort { $0.count > $1.count }
        if result.count > maxClusters {
            result = Array(result.prefix(maxClusters))
        }
        return result
    }

    /// A region that fits all points, with some padding.
    static func region(fitting points: [GeoPoint]) -> MKCoordinateRegion? {
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude)
            maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude)
            maxLon = max(maxLon, p.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: min(max((maxLat - minLat) * 1.4, 0.02), 170),
            longitudeDelta: min(max((maxLon - minLon) * 1.4, 0.02), 340)
        )
        return MKCoordinateRegion(center: center, span: span)
    }
}
