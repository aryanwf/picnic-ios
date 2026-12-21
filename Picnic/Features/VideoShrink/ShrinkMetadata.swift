import AVFoundation
import CoreLocation
import CoreMedia
import Foundation

/// The file-level metadata written into a shrunk copy (`AVAssetExportSession.metadata`), so the date, place and
/// camera details travel with the `.mov` itself when it's exported, AirDropped or opened in another app.
///
/// Platform-neutral on purpose (AVFoundation, CoreLocation and Foundation only, no UIKit or Photos): CI compiles
/// this file into a macOS command-line check (`scripts/shrink-metadata-check`) that exports a real video through
/// these same functions and reads the result back.
enum ShrinkMetadata {
    /// One source metadata item with its value already loaded.
    struct Entry {
        var identifier: AVMetadataIdentifier
        var value: NSCopying & NSObjectProtocol
        var dataType: String?
        var extendedLanguageTag: String?
        var locale: Locale?
        var commonKey: AVMetadataKey?
    }

    /// What the photo library says about the original. It wins over the file when they disagree, because that's
    /// what the user sees (and may have edited) in Photos.
    struct Library {
        var creationDate: Date?
        var location: CLLocation?
        /// Photos reads the location from the file on import, so a library asset without one means the user
        /// removed it. When true, a missing `location` also drops the embedded one instead of leaking it.
        var locationIsAuthoritative = true
    }

    static let locationAccuracyIdentifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.location.accuracy.horizontal")

    /// Keys (QuickTime metadata, `mdta`) that describe the original file rather than the moment, and would be wrong
    /// on a re-encoded copy: the Live Photo pairing ID, frame-rate and depth/spatial data the export doesn't carry,
    /// and the original's signature.
    static let staleKeyPrefixes = [
        "com.apple.quicktime.content.identifier",
        "com.apple.quicktime.live-photo",
        "com.apple.quicktime.still-image-time",
        "com.apple.quicktime.full-frame-rate-playback-intent",
        "com.apple.quicktime.cinematic-video",
        "com.apple.quicktime.spatial",
        "com.apple.quicktime.video-orientation",
        "com.apple.photos.originating.signature",
    ]

    /// Two dates this close are the same moment (files store whole seconds).
    static let dateTolerance: TimeInterval = 2
    /// Two locations this close are the same place.
    static let locationTolerance: CLLocationDistance = 100

    // MARK: Building

    /// Every metadata item of `asset` with its value loaded. Items whose value can't be loaded are skipped.
    static func entries(of asset: AVAsset) async -> [Entry] {
        guard let items = try? await asset.load(.metadata) else { return [] }
        var entries: [Entry] = []
        for item in items {
            guard let identifier = item.identifier else { continue }
            let loaded: (NSCopying & NSObjectProtocol)? = (try? await item.load(.value)) ?? nil
            guard let value = loaded else { continue }
            entries.append(Entry(
                identifier: identifier,
                value: value,
                dataType: item.dataType,
                extendedLanguageTag: item.extendedLanguageTag,
                locale: item.locale,
                commonKey: item.commonKey
            ))
        }
        return entries
    }

    /// The items to set as `session.metadata`: the source's QuickTime metadata minus stale keys, with the creation
    /// date and location filled in (or corrected) from `library`.
    static func exportItems(from source: [Entry], library: Library?) -> [AVMetadataItem] {
        plan(source: source, library: library).map(makeItem)
    }

    /// The pure part of `exportItems`, as entries.
    static func plan(source: [Entry], library: Library?) -> [Entry] {
        var entries = source.filter { isWritable($0) && !isStale($0) }

        if let date = library?.creationDate {
            let embedded = entries.filter(isDate)
            let parsed = embedded.compactMap { self.date(from: $0.value) }
            let agrees = parsed.contains { abs($0.timeIntervalSince(date)) <= dateTolerance }
            // Unparseable embedded dates are left alone rather than guessed at.
            if embedded.isEmpty || (!parsed.isEmpty && !agrees) {
                entries.removeAll(where: isDate)
                entries.append(dateEntry(date))
            }
        }

        if let library {
            if let location = library.location {
                let embedded = entries.filter(isLocation)
                let parsed = embedded.compactMap { parseISO6709(string(from: $0.value) ?? "") }
                let agrees = parsed.contains { $0.distance(from: location) <= locationTolerance }
                if embedded.isEmpty || (!parsed.isEmpty && !agrees) {
                    entries.removeAll(where: isLocationRelated)
                    entries.append(contentsOf: locationEntries(location))
                }
            } else if library.locationIsAuthoritative {
                entries.removeAll(where: isLocationRelated)
            }
        }
        return entries
    }

    static func makeItem(_ entry: Entry) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = entry.identifier
        item.value = entry.value
        if let dataType = entry.dataType {
            item.dataType = dataType
        }
        item.extendedLanguageTag = entry.extendedLanguageTag
        item.locale = entry.locale
        return item
    }

    static func dateEntry(_ date: Date, timeZone: TimeZone = .current) -> Entry {
        Entry(
            identifier: .quickTimeMetadataCreationDate,
            value: iso8601(date, timeZone: timeZone) as NSString,
            dataType: kCMMetadataBaseDataType_UTF8 as String,
            commonKey: .commonKeyCreationDate
        )
    }

    static func locationEntries(_ location: CLLocation) -> [Entry] {
        var entries = [Entry(
            identifier: .quickTimeMetadataLocationISO6709,
            value: iso6709(location) as NSString,
            dataType: kCMMetadataBaseDataType_UTF8 as String,
            commonKey: .commonKeyLocation
        )]
        if location.horizontalAccuracy > 0 {
            entries.append(Entry(
                identifier: locationAccuracyIdentifier,
                value: String(format: "%.6f", location.horizontalAccuracy) as NSString,
                dataType: kCMMetadataBaseDataType_UTF8 as String
            ))
        }
        return entries
    }

    // MARK: Classifying

    private static func key(of entry: Entry) -> String? {
        guard AVMetadataItem.keySpace(forIdentifier: entry.identifier) == .quickTimeMetadata else { return nil }
        let raw = entry.identifier.rawValue
        guard let slash = raw.firstIndex(of: "/") else { return nil }
        return String(raw[raw.index(after: slash)...])
    }

    /// QuickTime metadata and user data are what a `.mov` can hold; anything else is left to the date/location fill.
    static func isWritable(_ entry: Entry) -> Bool {
        let space = AVMetadataItem.keySpace(forIdentifier: entry.identifier)
        return space == .quickTimeMetadata || space == .quickTimeUserData
    }

    static func isStale(_ entry: Entry) -> Bool {
        guard let key = key(of: entry) else { return false }
        return staleKeyPrefixes.contains { key.hasPrefix($0) }
    }

    static func isDate(_ entry: Entry) -> Bool {
        entry.commonKey == .commonKeyCreationDate
            || entry.identifier == .quickTimeMetadataCreationDate
            || entry.identifier == .quickTimeUserDataCreationDate
    }

    static func isLocation(_ entry: Entry) -> Bool {
        entry.commonKey == .commonKeyLocation
            || entry.identifier == .quickTimeMetadataLocationISO6709
            || entry.identifier == .quickTimeUserDataLocationISO6709
    }

    /// The location itself plus the items that only make sense next to it (accuracy, name, note, …).
    static func isLocationRelated(_ entry: Entry) -> Bool {
        if isLocation(entry) { return true }
        return key(of: entry)?.hasPrefix("com.apple.quicktime.location.") ?? false
    }

    // MARK: Formats

    static func iso8601(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Reads a creation date value: a date, or a string such as "2024-05-01T12:34:56+0200" (Apple's own format),
    /// "2024-05-01T10:34:56Z" or "2024-05-01T12:34:56.123+02:00".
    static func date(from value: NSCopying & NSObjectProtocol) -> Date? {
        if let date = value as? Date { return date }
        guard let string = string(from: value) else { return nil }
        return parseDate(string)
    }

    static func parseDate(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        for options in [ISO8601DateFormatter.Options.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = options
            if let date = iso.date(from: trimmed) { return date }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    static func string(from value: NSCopying & NSObjectProtocol) -> String? {
        if let string = value as? String { return string }
        if let data = value as? Data { return String(data: data, encoding: .utf8) }
        return nil
    }

    /// ISO 6709 the way iPhones write it: "+37.3318-122.0312+010.000/" (altitude only when known).
    static func iso6709(_ location: CLLocation) -> String {
        let coordinate = location.coordinate
        var text = String(format: "%+08.4f%+09.4f", coordinate.latitude, coordinate.longitude)
        if location.verticalAccuracy >= 0 {
            text += String(format: "%+08.3f", location.altitude)
        }
        return text + "/"
    }

    /// Parses ISO 6709 point strings in decimal degrees ("+37.3318-122.0312+010.000/") or degrees-minutes(-seconds)
    /// ("+4043.1-07359.9/"). Nil if it isn't one.
    static func parseISO6709(_ string: String) -> CLLocation? {
        var parts: [String] = []
        var current = ""
        for character in string {
            if character == "+" || character == "-" {
                if !current.isEmpty { parts.append(current) }
                current = String(character)
            } else if ("0"..."9").contains(character) || character == "." {
                guard !current.isEmpty else { return nil }
                current.append(character)
            } else {
                break
            }
        }
        if !current.isEmpty { parts.append(current) }
        guard parts.count >= 2,
              let latitude = degrees(parts[0], degreeDigits: 2),
              let longitude = degrees(parts[1], degreeDigits: 3),
              abs(latitude) <= 90, abs(longitude) <= 180
        else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        if parts.count >= 3, let altitude = Double(parts[2]) {
            return CLLocation(coordinate: coordinate, altitude: altitude, horizontalAccuracy: 0, verticalAccuracy: 0, timestamp: Date())
        }
        return CLLocation(latitude: latitude, longitude: longitude)
    }

    /// "+37.33" (degrees), "+3719.9" (degrees and minutes) or "+371954.1" (degrees, minutes, seconds).
    private static func degrees(_ part: String, degreeDigits: Int) -> Double? {
        guard let sign = part.first, part.count > 1 else { return nil }
        let body = part.dropFirst()
        let integerDigits = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first?.count ?? 0
        guard let number = Double(body) else { return nil }
        let magnitude: Double
        switch integerDigits - degreeDigits {
        case ...0:
            magnitude = number
        case 2:
            let whole = (number / 100).rounded(.down)
            magnitude = whole + (number - whole * 100) / 60
        case 4:
            let whole = (number / 10_000).rounded(.down)
            let minutes = ((number - whole * 10_000) / 100).rounded(.down)
            let seconds = number - whole * 10_000 - minutes * 100
            magnitude = whole + minutes / 60 + seconds / 3600
        default:
            return nil
        }
        return sign == "-" ? -magnitude : magnitude
    }
}
