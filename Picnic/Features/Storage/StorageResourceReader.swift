import Foundation
import Photos
import UniformTypeIdentifiers

/// What one asset costs, split by `StorageCategory`. Cached on disk by `StorageMeasurer`, so the coding keys are
/// short and stable.
struct StorageEntry: Codable, Sendable {
    /// `PHAsset.localIdentifier`
    var id: String
    /// `modificationDate` as seconds since the reference date, 0 when unknown. A different value re-measures.
    var modified: Double
    /// `creationDate` as seconds since the reference date, 0 when unknown.
    var created: Double
    /// Bytes per category, indexed by `StorageCategory.index`.
    var bytes: [Int64]
    /// Bytes of rendered edits (`.fullSizePhoto`), already counted in the photo categories.
    var renderBytes: Int64
    /// Bytes whose resource says it's on this iPhone.
    var localBytes: Int64
    /// Bytes whose resource says it's only in iCloud.
    var cloudBytes: Int64
    /// Bytes whose resource doesn't say.
    var unknownLocationBytes: Int64
    /// `Flags` raw value.
    var flags: UInt8

    struct Flags: OptionSet, Sendable {
        let rawValue: UInt8
        /// A camera-sized JPEG with a camera-style file name (Most Compatible).
        static let cameraJPEG = Flags(rawValue: 1 << 0)
        /// A HEIC/HEIF from the camera (High Efficiency).
        static let cameraHEIC = Flags(rawValue: 1 << 1)
        /// At least one resource had no readable size, so the total is a floor.
        static let missingSize = Flags(rawValue: 1 << 2)
    }

    enum CodingKeys: String, CodingKey {
        case id = "i", modified = "m", created = "c", bytes = "b", renderBytes = "r"
        case localBytes = "l", cloudBytes = "o", unknownLocationBytes = "u", flags = "f"
    }

    var total: Int64 { bytes.reduce(0, +) }

    var flagSet: Flags { Flags(rawValue: flags) }

    func bytes(in category: StorageCategory) -> Int64 {
        let index = category.index
        return index < bytes.count ? bytes[index] : 0
    }

    static func stamp(_ date: Date?) -> Double {
        date?.timeIntervalSinceReferenceDate ?? 0
    }
}

/// Reads resource metadata for the storage breakdown. Never loads image or video data.
///
/// `fileSize` and `locallyAvailable` aren't public `PHAssetResource` API. They're read through KVC, which raises
/// an Objective-C exception (and crashes) on a key the object doesn't have, so every read checks
/// `responds(to:)` first and treats a missing key as "unknown".
enum StorageResourceReader {
    private static let fileSizeSelector = NSSelectorFromString("fileSize")
    private static let locallyAvailableSelector = NSSelectorFromString("locallyAvailable")

    /// The resource's size in bytes, or nil when PhotoKit doesn't expose it.
    static func fileSize(of resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: fileSizeSelector) else { return nil }
        guard let number = resource.value(forKey: "fileSize") as? NSNumber else { return nil }
        let value = number.int64Value
        return value >= 0 ? value : nil
    }

    /// Whether the resource's file is on this iPhone, or nil when PhotoKit doesn't say.
    static func isLocallyAvailable(_ resource: PHAssetResource) -> Bool? {
        guard resource.responds(to: locallyAvailableSelector) else { return nil }
        return (resource.value(forKey: "locallyAvailable") as? NSNumber)?.boolValue
    }

    /// Photos taken within this window count toward the Most Compatible tip.
    static let recentWindow: TimeInterval = 730 * 24 * 3600
    /// Pixel count above which a JPEG looks like it came from the camera rather than a chat app or the web.
    private static let cameraPixelFloor = 8_000_000

    static func measure(_ asset: PHAsset) -> StorageEntry {
        let resources = PHAssetResource.assetResources(for: asset)
        var bytes = [Int64](repeating: 0, count: StorageCategory.count)
        var renders: Int64 = 0
        var local: Int64 = 0
        var cloud: Int64 = 0
        var unknown: Int64 = 0
        var flags: StorageEntry.Flags = []

        let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        let isBurstExtra = asset.burstIdentifier != nil && !asset.representsBurst
        let isEdited = resources.contains { $0.type == .adjustmentData }

        for resource in resources {
            guard let size = fileSize(of: resource) else {
                flags.insert(.missingSize)
                continue
            }
            guard size > 0 else { continue }

            var category: StorageCategory
            switch resource.type {
            case .pairedVideo, .fullSizePairedVideo, .adjustmentBasePairedVideo:
                category = .livePhotoMotion
            case .video, .fullSizeVideo, .adjustmentBaseVideo:
                category = .videos
            case .photo:
                category = isEdited ? .editOriginals : stillCategory(for: resource)
            case .adjustmentBasePhoto:
                category = .editOriginals
            case .fullSizePhoto:
                category = stillCategory(for: resource)
                renders += size
            case .alternatePhoto:
                category = stillCategory(for: resource)
            default:
                category = .other
            }

            if isBurstExtra {
                category = .bursts
            } else if isScreenshot {
                switch category {
                case .heicPhotos, .jpegPhotos, .rawPhotos, .editOriginals:
                    category = .screenshots
                default:
                    break
                }
            }

            bytes[category.index] += size
            switch isLocallyAvailable(resource) {
            case .some(true): local += size
            case .some(false): cloud += size
            case .none: unknown += size
            }
        }

        if !isScreenshot, !isBurstExtra,
           let original = resources.first(where: { $0.type == .photo }) {
            flags.formUnion(cameraFlags(for: original, asset: asset))
        }

        return StorageEntry(
            id: asset.localIdentifier,
            modified: StorageEntry.stamp(asset.modificationDate),
            created: StorageEntry.stamp(asset.creationDate),
            bytes: bytes,
            renderBytes: renders,
            localBytes: local,
            cloudBytes: cloud,
            unknownLocationBytes: unknown,
            flags: flags.rawValue
        )
    }

    /// HEIC, RAW or "JPEG & PNG" (everything else) from the resource's type identifier.
    static func stillCategory(for resource: PHAssetResource) -> StorageCategory {
        let identifier = resource.uniformTypeIdentifier
        if let type = UTType(identifier) {
            if type.conforms(to: .heic) || type.conforms(to: .heif) { return .heicPhotos }
            if type.conforms(to: .rawImage) { return .rawPhotos }
        }
        let lowered = identifier.lowercased()
        if lowered.contains("heic") || lowered.contains("heif") { return .heicPhotos }
        if lowered.contains("raw-image") || lowered.hasSuffix(".dng") { return .rawPhotos }
        return .jpegPhotos
    }

    /// Flags a recent, camera-sized photo with a camera-style name ("IMG_1234.JPG") as Most Compatible or High
    /// Efficiency. It's a heuristic: Picnic can't read the camera setting, only what the files look like.
    private static func cameraFlags(for resource: PHAssetResource, asset: PHAsset) -> StorageEntry.Flags {
        guard asset.mediaType == .image,
              asset.sourceType.contains(.typeUserLibrary),
              let created = asset.creationDate,
              Date().timeIntervalSince(created) < recentWindow,
              asset.pixelWidth * asset.pixelHeight >= cameraPixelFloor else { return [] }
        let name = resource.originalFilename.uppercased()
        guard name.hasPrefix("IMG_") else { return [] }
        switch stillCategory(for: resource) {
        case .heicPhotos: return .cameraHEIC
        case .jpegPhotos:
            return name.hasSuffix(".JPG") || name.hasSuffix(".JPEG") ? .cameraJPEG : []
        default: return []
        }
    }
}
