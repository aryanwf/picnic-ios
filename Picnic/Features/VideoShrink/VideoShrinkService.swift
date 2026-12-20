import AVFoundation
import Foundation
import Photos

/// A video in the library with its on-disk size.
struct ShrinkVideoItem: Identifiable, Hashable, Sendable {
    let id: String
    let bytes: Int64
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
    let date: Date?
    /// The file came from Video Shrink (see `ShrunkCopy.filePrefix`).
    let hasShrinkFilename: Bool

    /// Reads the asset's resources, so call it off the main thread.
    init(asset: PHAsset) {
        id = asset.localIdentifier
        bytes = PhotoLibraryService.byteSize(of: asset)
        duration = asset.duration
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        date = asset.creationDate
        hasShrinkFilename = ShrunkCopy.hasShrinkFilename(PHAssetResource.assetResources(for: asset))
    }

    var shortSide: Int { min(pixelWidth, pixelHeight) }

    var resolutionLabel: String {
        switch shortSide {
        case 2160...: return "4K"
        case 1440..<2160: return "1440p"
        case 1080..<1440: return "1080p"
        case 720..<1080: return "720p"
        default: return "\(shortSide)p"
        }
    }

    var durationText: String { ShrinkFormat.duration(duration) }

    /// Average bitrate in bits per second.
    var bitrate: Double {
        guard duration > 0 else { return 0 }
        return Double(bytes) * 8 / duration
    }
}

/// Re-encode presets. AVFoundation has no HEVC 720p preset, so 720p uses H.264.
enum ShrinkPreset: String, CaseIterable, Identifiable {
    case hevc1080, p720, hevcOriginal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hevc1080: return "1080p · HEVC"
        case .p720: return "720p"
        case .hevcOriginal: return "Original size · HEVC"
        }
    }

    var detail: String {
        switch self {
        case .hevc1080: return "Great quality, much smaller. Best for 4K videos."
        case .p720: return "Smallest file. Fine for phones and chats."
        case .hevcOriginal: return "Keeps the resolution. Helps most with older H.264 videos."
        }
    }

    var presetName: String {
        switch self {
        case .hevc1080: return AVAssetExportPresetHEVC1920x1080
        case .p720: return AVAssetExportPreset1280x720
        case .hevcOriginal: return AVAssetExportPresetHEVCHighestQuality
        }
    }

    /// Rough output size for `seconds` of `item`. Never more than the original share of the file.
    func estimatedBytes(for item: ShrinkVideoItem, seconds: TimeInterval) -> Int64 {
        guard item.duration > 0, seconds > 0 else { return 0 }
        let fraction = min(1, seconds / item.duration)
        let originalShare = Double(item.bytes) * fraction
        let audio = 160_000.0
        let video: Double
        switch self {
        case .hevc1080:
            video = item.shortSide > 1080 ? 7_500_000 : min(7_500_000, item.bitrate * 0.6)
        case .p720:
            video = item.shortSide > 720 ? 4_500_000 : min(4_500_000, item.bitrate * 0.8)
        case .hevcOriginal:
            video = item.bitrate * 0.6
        }
        let estimate = (video + audio) * seconds / 8
        return Int64(min(originalShare, estimate))
    }
}

enum ShrinkFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum VideoShrinkService {
    /// The video's `AVAsset` (downloads from iCloud if needed).
    static func loadAVAsset(for asset: PHAsset) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        return await withCheckedContinuation { (continuation: CheckedContinuation<AVAsset?, Never>) in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                continuation.resume(returning: avAsset)
            }
        }
    }

    static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Saves the video as a new asset with the original's date, location and favorite flag.
    /// Returns the new asset's `localIdentifier` (nil if Photos didn't report one).
    static func saveCopy(at url: URL, like original: PHAsset) async throws -> String? {
        let date = original.creationDate
        let location = original.location
        let favorite = original.isFavorite
        let created = CreatedIdentifier()
        try await PHPhotoLibrary.shared().performChanges {
            guard let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) else { return }
            request.creationDate = date
            request.location = location
            request.isFavorite = favorite
            created.value = request.placeholderForCreatedAsset?.localIdentifier
        }
        return created.value
    }
}

/// Carries the placeholder ID out of the `performChanges` block, which runs on Photos' own queue.
private final class CreatedIdentifier: @unchecked Sendable {
    var value: String?
}
