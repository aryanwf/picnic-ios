import Foundation

/// One asset in a category list, with the bytes it contributes to that category.
struct StorageItem: Identifiable, Hashable, Sendable {
    let id: String
    let bytes: Int64
}

/// The storage breakdown shown on screen, derived from the cached `StorageEntry` values.
struct StorageSummary: Equatable, Sendable {
    struct Slice: Identifiable, Equatable, Sendable {
        let category: StorageCategory
        let bytes: Int64
        /// Assets with any bytes in this category.
        let count: Int
        var id: String { category.rawValue }
    }

    struct Month: Identifiable, Equatable, Sendable {
        let month: YearMonth
        let bytes: Int64
        let count: Int
        var id: String { month.key }
    }

    /// Every category with bytes, largest first.
    var slices: [Slice]
    var totalBytes: Int64
    var itemCount: Int
    var localBytes: Int64
    var cloudBytes: Int64
    var unknownLocationBytes: Int64
    /// Rendered edits, included in the photo rows.
    var renderBytes: Int64
    /// Assets with a resource whose size couldn't be read.
    var missingSizeCount: Int
    /// The biggest months by bytes, biggest first.
    var months: [Month]
    /// The largest assets by total bytes.
    var largest: [StorageItem]
    /// Recent camera-style JPEGs and HEICs, for the Most Compatible tip.
    var recentCameraJPEG: Int
    var recentCameraHEIC: Int
    var measuredAt: Date
    /// Whether limited access was on, so only the picked photos were measured.
    var isLimited: Bool

    static let monthLimit = 6
    static let largestLimit = 20

    func slice(_ category: StorageCategory) -> Slice? {
        slices.first { $0.category == category }
    }

    func fraction(of bytes: Int64) -> Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(bytes) / Double(totalBytes)))
    }

    /// "23%", "< 1%" for small non-zero shares.
    func percentText(of bytes: Int64) -> String {
        let percent = fraction(of: bytes) * 100
        if bytes > 0 && percent < 0.5 { return "< 1%" }
        return "\(Int(percent.rounded()))%"
    }

    /// Whether the camera looks set to Most Compatible: a fair number of recent camera JPEGs that outnumber or
    /// keep up with the HEICs.
    var suggestsMostCompatible: Bool {
        let total = recentCameraJPEG + recentCameraHEIC
        guard recentCameraJPEG >= 50, total > 0 else { return false }
        return Double(recentCameraJPEG) / Double(total) >= 0.3
    }

    /// Whether PhotoKit reported where any bytes live.
    var knowsLocation: Bool {
        localBytes + cloudBytes > 0
    }

    static func make(from entries: [String: StorageEntry], isLimited: Bool, now: Date = Date()) -> StorageSummary {
        var categoryBytes = [Int64](repeating: 0, count: StorageCategory.count)
        var categoryCounts = [Int](repeating: 0, count: StorageCategory.count)
        var total: Int64 = 0
        var local: Int64 = 0
        var cloud: Int64 = 0
        var unknown: Int64 = 0
        var renders: Int64 = 0
        var missing = 0
        var jpeg = 0
        var heic = 0
        var monthBytes: [YearMonth: (bytes: Int64, count: Int)] = [:]
        var largest: [StorageItem] = []
        var largestFloor: Int64 = 0
        let calendar = Calendar.current
        let recentStart = now.addingTimeInterval(-StorageResourceReader.recentWindow).timeIntervalSinceReferenceDate

        for entry in entries.values {
            let entryTotal = entry.total
            total += entryTotal
            for index in 0..<min(entry.bytes.count, StorageCategory.count) where entry.bytes[index] > 0 {
                categoryBytes[index] += entry.bytes[index]
                categoryCounts[index] += 1
            }
            local += entry.localBytes
            cloud += entry.cloudBytes
            unknown += entry.unknownLocationBytes
            renders += entry.renderBytes
            let flags = entry.flagSet
            if flags.contains(.missingSize) { missing += 1 }
            if entry.created >= recentStart {
                if flags.contains(.cameraJPEG) { jpeg += 1 }
                if flags.contains(.cameraHEIC) { heic += 1 }
            }
            if entry.created != 0 {
                let month = YearMonth(date: Date(timeIntervalSinceReferenceDate: entry.created), calendar: calendar)
                let current = monthBytes[month] ?? (bytes: 0, count: 0)
                monthBytes[month] = (bytes: current.bytes + entryTotal, count: current.count + 1)
            }
            if entryTotal > 0 && (largest.count < largestLimit || entryTotal > largestFloor) {
                largest.append(StorageItem(id: entry.id, bytes: entryTotal))
                if largest.count > largestLimit * 4 {
                    largest.sort { $0.bytes > $1.bytes }
                    largest.removeLast(largest.count - largestLimit)
                    largestFloor = largest.last?.bytes ?? 0
                }
            }
        }

        largest.sort { $0.bytes > $1.bytes || ($0.bytes == $1.bytes && $0.id < $1.id) }
        let slices = StorageCategory.allCases.compactMap { category -> Slice? in
            let bytes = categoryBytes[category.index]
            guard bytes > 0 else { return nil }
            return Slice(category: category, bytes: bytes, count: categoryCounts[category.index])
        }
        .sorted { $0.bytes > $1.bytes }

        let months = monthBytes
            .map { Month(month: $0.key, bytes: $0.value.bytes, count: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(monthLimit)

        return StorageSummary(
            slices: slices,
            totalBytes: total,
            itemCount: entries.count,
            localBytes: local,
            cloudBytes: cloud,
            unknownLocationBytes: unknown,
            renderBytes: renders,
            missingSizeCount: missing,
            months: Array(months),
            largest: Array(largest.prefix(largestLimit)),
            recentCameraJPEG: jpeg,
            recentCameraHEIC: heic,
            measuredAt: now,
            isLimited: isLimited
        )
    }
}
