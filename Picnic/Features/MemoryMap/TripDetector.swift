import Foundation
import SwiftData

/// A trip found in the library, before it is saved as a `Trip` model.
struct DetectedTrip: Sendable {
    let startDate: Date
    let endDate: Date
    let center: GeoPoint
    /// Oldest first.
    let assetIDs: [String]
}

/// Finds "home" and trips from photo locations and times (spec N4).
///
/// - Home: the most common ~11 km grid cell, preferring night-time photos (8 pm to 6 am) when there are enough.
/// - Trips: runs of photos taken more than `awayDistance` from home. A run ends when a photo is taken near home
///   again, or when there is a gap of more than `maxGap` between photos.
enum TripDetector {
    static let homeCell: Double = 0.1
    static let awayDistance: Double = 80_000
    static let maxGap: TimeInterval = 48 * 3600
    static let minPhotos = 6

    static func homeLocation(of photos: [GeoPhoto], calendar: Calendar = .current) -> GeoPoint? {
        guard !photos.isEmpty else { return nil }
        let night = photos.filter { photo in
            guard let date = photo.date else { return false }
            let hour = calendar.component(.hour, from: date)
            return hour >= 20 || hour < 6
        }
        let pool = night.count >= 30 ? night : photos

        var buckets: [String: [GeoPhoto]] = [:]
        for photo in pool {
            let key = "\(Int(floor(photo.latitude / homeCell))):\(Int(floor(photo.longitude / homeCell)))"
            buckets[key, default: []].append(photo)
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }), !best.isEmpty else { return nil }
        let lat = best.reduce(0.0) { $0 + $1.latitude } / Double(best.count)
        let lon = best.reduce(0.0) { $0 + $1.longitude } / Double(best.count)
        return GeoPoint(latitude: lat, longitude: lon)
    }

    static func detectTrips(in photos: [GeoPhoto], home: GeoPoint) -> [DetectedTrip] {
        let dated = photos
            .filter { $0.date != nil }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }

        var trips: [DetectedTrip] = []
        var current: [GeoPhoto] = []

        func close() {
            defer { current = [] }
            guard current.count >= minPhotos,
                  let start = current.first?.date,
                  let end = current.last?.date else { return }
            let lat = current.reduce(0.0) { $0 + $1.latitude } / Double(current.count)
            let lon = current.reduce(0.0) { $0 + $1.longitude } / Double(current.count)
            trips.append(DetectedTrip(
                startDate: start,
                endDate: end,
                center: GeoPoint(latitude: lat, longitude: lon),
                assetIDs: current.map(\.id)
            ))
        }

        for photo in dated {
            let isAway = photo.point.distance(to: home) > awayDistance
            if isAway {
                if let last = current.last?.date, let date = photo.date, date.timeIntervalSince(last) > maxGap {
                    close()
                }
                current.append(photo)
            } else if !current.isEmpty {
                close()
            }
        }
        close()
        return trips.sorted { $0.startDate > $1.startDate }
    }

    /// "May 2023", the title used until reverse geocoding finds a place name.
    static func placeholderTitle(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return formatter.string(from: date)
    }

    /// "Lisbon, May 2023"
    static func title(place: String, date: Date) -> String {
        "\(place), \(placeholderTitle(for: date))"
    }

    static func isPlaceholderTitle(_ title: String) -> Bool {
        !title.contains(",")
    }
}

/// Saves detected trips into SwiftData, reusing existing `Trip` rows when they overlap in time so IDs stay stable.
@MainActor
enum TripStore {
    @discardableResult
    static func save(_ detected: [DetectedTrip], home: GeoPoint?, photos: [GeoPhoto], context: ModelContext) -> [Trip] {
        if let home {
            let prefs = context.userPrefs()
            prefs.homeLatitude = home.latitude
            prefs.homeLongitude = home.longitude
        }

        let photoByID: [String: GeoPhoto] = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var existing: [Trip] = (try? context.fetch(FetchDescriptor<Trip>())) ?? []

        let neededIDs = Set(detected.flatMap(\.assetIDs))
        var records: [String: AssetRecord] = [:]
        if !neededIDs.isEmpty {
            for record in (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? [] where neededIDs.contains(record.assetID) {
                records[record.assetID] = record
            }
        }

        var saved: [Trip] = []
        for found in detected {
            let trip: Trip
            if let index = existing.firstIndex(where: { $0.startDate <= found.endDate && $0.endDate >= found.startDate }) {
                trip = existing.remove(at: index)
                let moved = GeoPoint(latitude: trip.centerLat, longitude: trip.centerLon).distance(to: found.center) > 50_000
                if moved {
                    trip.title = TripDetector.placeholderTitle(for: found.startDate)
                }
                trip.startDate = found.startDate
                trip.endDate = found.endDate
                trip.centerLat = found.center.latitude
                trip.centerLon = found.center.longitude
            } else {
                trip = Trip(
                    title: TripDetector.placeholderTitle(for: found.startDate),
                    startDate: found.startDate,
                    endDate: found.endDate,
                    centerLat: found.center.latitude,
                    centerLon: found.center.longitude
                )
                context.insert(trip)
            }

            var members: [AssetRecord] = []
            members.reserveCapacity(found.assetIDs.count)
            for id in found.assetIDs {
                if let record = records[id] {
                    members.append(record)
                } else {
                    let photo = photoByID[id]
                    let record = AssetRecord(
                        assetID: id,
                        creationDate: photo?.date,
                        mediaType: photo?.mediaType ?? 0,
                        latitude: photo?.latitude,
                        longitude: photo?.longitude
                    )
                    context.insert(record)
                    records[id] = record
                    members.append(record)
                }
            }
            trip.assets = members
            saved.append(trip)
        }

        for stale in existing {
            context.delete(stale)
        }
        try? context.save()
        return saved
    }
}

extension Trip {
    /// Asset IDs, oldest first.
    var sortedAssetIDs: [String] {
        assets
            .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            .map(\.assetID)
    }

    var undecidedAssetIDs: [String] {
        assets
            .filter { $0.decision == .undecided }
            .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            .map(\.assetID)
    }

    var isConquered: Bool {
        !assets.isEmpty && assets.allSatisfy { $0.decision != .undecided }
    }

    /// "12–18 May 2023"
    var dateRangeText: String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: startDate, to: endDate)
    }

    /// The deck for "Swipe this trip". Skips photos already sorted, unless all of them are.
    var deck: DeckSource {
        let remaining = undecidedAssetIDs
        return .assets(kind: .trip, title: title, ref: id.uuidString, assetIDs: remaining.isEmpty ? sortedAssetIDs : remaining)
    }
}
