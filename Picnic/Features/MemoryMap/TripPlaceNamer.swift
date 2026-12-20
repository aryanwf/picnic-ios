import CoreLocation
import Foundation

/// Reverse geocodes trip centers into place names ("Lisbon"), with a disk cache and rate limiting.
/// Apple throttles `CLGeocoder`, so requests run one at a time with a minimum spacing.
actor TripPlaceNamer {
    static let shared = TripPlaceNamer()

    private static let cacheKey = "memoryMap.placeNames"
    private let geocoder = CLGeocoder()
    private let minInterval: TimeInterval = 1.5
    private var nextSlot: Date = .distantPast
    private var cache: [String: String]

    init() {
        cache = (UserDefaults.standard.dictionary(forKey: Self.cacheKey) as? [String: String]) ?? [:]
    }

    private static func key(_ point: GeoPoint) -> String {
        String(format: "%.2f,%.2f", point.latitude, point.longitude)
    }

    func cachedName(for point: GeoPoint) -> String? {
        cache[Self.key(point)]
    }

    /// The place name for a coordinate, or nil if geocoding fails (offline, throttled).
    func name(for point: GeoPoint) async -> String? {
        let key = Self.key(point)
        if let cached = cache[key] { return cached }

        // Reserve the next free slot before sleeping, so concurrent callers queue up.
        let now = Date()
        let slot = max(now, nextSlot)
        nextSlot = slot.addingTimeInterval(minInterval)
        let wait = slot.timeIntervalSince(now)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        if Task.isCancelled { return nil }

        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            guard let placemark = placemarks.first else { return nil }
            let name = placemark.locality
                ?? placemark.subAdministrativeArea
                ?? placemark.administrativeArea
                ?? placemark.country
                ?? placemark.inlandWater
                ?? placemark.ocean
            if let name {
                cache[key] = name
                UserDefaults.standard.set(cache, forKey: Self.cacheKey)
            }
            return name
        } catch {
            return nil
        }
    }
}
