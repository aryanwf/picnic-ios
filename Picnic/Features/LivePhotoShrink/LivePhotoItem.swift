import Foundation
import Photos
import UniformTypeIdentifiers

/// How a Live Photo is made smaller.
enum LivePhotoShrinkMode: String, CaseIterable, Identifiable, Sendable {
    /// The photo exactly as it is (the edited version if it was edited), without the motion.
    case stillOnly
    /// Still a Live Photo, with the photo re-encoded to HEIC and the motion re-encoded to HEVC.
    case keepMotion

    static let recommended: LivePhotoShrinkMode = .stillOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stillOnly: return "Still only"
        case .keepMotion: return "Keep motion, compress"
        }
    }

    var detail: String {
        switch self {
        case .stillOnly: return "Keeps the photo exactly as it is and drops the motion. Frees the most."
        case .keepMotion: return "Stays a Live Photo, with a lighter photo and motion."
        }
    }

    var systemImage: String {
        switch self {
        case .stillOnly: return "photo"
        case .keepMotion: return "livephoto"
        }
    }

    /// Rough size of the new copy (exact for Still only: it's the still's own file).
    func estimatedBytes(for item: LivePhotoItem) -> Int64 {
        switch self {
        case .stillOnly: return item.stillBytes
        case .keepMotion: return item.keepMotionEstimate
        }
    }

    func estimatedSaving(for item: LivePhotoItem) -> Int64 {
        max(0, item.bytes - estimatedBytes(for: item))
    }
}

/// Copies made from Live Photos. Their files are named `Picnic-Live-<UUID>.<ext>` and Photos keeps that name, so
/// they're recognised (and left out of the list) even without the store.
enum LivePhotoShrinkCopy {
    static let filePrefix = "Picnic-Live-"

    static func hasCopyFilename(_ resources: [PHAssetResource]) -> Bool {
        resources.contains { $0.originalFilename.hasPrefix(filePrefix) }
    }
}

/// A Live Photo with its file sizes and the estimated savings of both modes. Built from `PHAssetResource`
/// metadata only, never the files.
struct LivePhotoItem: Identifiable, Hashable, Sendable {
    /// A Live Photo saving at least this with Still only counts as a big win.
    static let bigWinBytes: Int64 = 5_000_000
    /// Rebuilt motion is about 3 s at ≈ 3.3 Mbit/s (see `LivePhotoBuilder.targetBitrate`).
    static let typicalRebuiltMotionBytes: Int64 = 1_300_000

    let id: String
    /// Every resource: still, motion, and for edited photos the originals, renders and edit data too.
    let bytes: Int64
    /// The still a copy starts from: the edited render if there is one, otherwise the original.
    let stillBytes: Int64
    /// The motion a Keep motion copy starts from (edited render first).
    let motionBytes: Int64
    let stillTypeIdentifier: String
    /// Edited in Photos (a rendered full-size photo or edit data).
    let isEdited: Bool
    /// Shown as Loop or Bounce in Photos.
    let isLoopOrBounce: Bool
    /// False when a file to read is only in iCloud; nil when PhotoKit doesn't say.
    let isLocal: Bool?
    let pixelWidth: Int
    let pixelHeight: Int
    let date: Date?
    let modificationDate: Date?
    /// Made by Picnic (Live or Video Shrink file name).
    let isPicnicCopy: Bool
    let keepMotionEstimate: Int64

    /// Reads the asset's resources (sizes only), so call it off the main thread. Nil when the asset has no motion.
    init?(asset: PHAsset) {
        let resources = PHAssetResource.assetResources(for: asset)
        var photo: PHAssetResource?
        var fullSizePhoto: PHAssetResource?
        var pairedVideo: PHAssetResource?
        var fullSizePairedVideo: PHAssetResource?
        var hasAdjustments = false
        var total: Int64 = 0
        for resource in resources {
            total += AssetResourceInfo.fileSize(of: resource)
            switch resource.type {
            case .photo: photo = resource
            case .fullSizePhoto: fullSizePhoto = resource
            case .pairedVideo: pairedVideo = resource
            case .fullSizePairedVideo: fullSizePairedVideo = resource
            case .adjustmentData: hasAdjustments = true
            default: break
            }
        }
        guard let still = fullSizePhoto ?? photo, let motion = fullSizePairedVideo ?? pairedVideo else { return nil }

        id = asset.localIdentifier
        bytes = total
        stillBytes = AssetResourceInfo.fileSize(of: still)
        motionBytes = AssetResourceInfo.fileSize(of: motion)
        stillTypeIdentifier = still.uniformTypeIdentifier
        isEdited = fullSizePhoto != nil || hasAdjustments
        isLoopOrBounce = asset.playbackStyle == .videoLooping
        let availability = [still, motion].map(AssetResourceInfo.isLocallyAvailable)
        if availability.contains(false) {
            isLocal = false
        } else if availability.contains(where: { $0 == nil }) {
            isLocal = nil
        } else {
            isLocal = true
        }
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        date = asset.creationDate
        modificationDate = asset.modificationDate
        isPicnicCopy = LivePhotoShrinkCopy.hasCopyFilename(resources) || ShrunkCopy.hasShrinkFilename(resources)

        let stillIsHEIC = UTType(still.uniformTypeIdentifier)?.conforms(to: .heic) ?? false
        let stillEstimate = Int64(Double(stillBytes) * (stillIsHEIC ? 0.75 : 0.45))
        let motionEstimate = min(Int64(Double(motionBytes) * 0.8), Self.typicalRebuiltMotionBytes)
        keepMotionEstimate = stillBytes > 0 ? stillEstimate + max(0, motionEstimate) : 0
    }

    var needsDownload: Bool { isLocal == false }

    /// What dropping the motion frees: about the paired video (plus edit renders for edited photos).
    var stillOnlySaving: Int64 { LivePhotoShrinkMode.stillOnly.estimatedSaving(for: self) }

    var isBigWin: Bool { stillOnlySaving >= Self.bigWinBytes }

    func saving(_ mode: LivePhotoShrinkMode) -> Int64 { mode.estimatedSaving(for: self) }

    var megapixelsLabel: String {
        let megapixels = Double(pixelWidth * pixelHeight) / 1_000_000
        return megapixels >= 1 ? "\(Int(megapixels.rounded())) MP" : "\(pixelWidth)×\(pixelHeight)"
    }
}
