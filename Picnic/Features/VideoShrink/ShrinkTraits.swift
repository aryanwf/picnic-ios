import AVFoundation
import Photos

/// What the video track says about a video: frame rate, HDR, and whether the file is on the device at all.
/// Read with `probe`, which never downloads from iCloud.
struct ShrinkTraits: Hashable, Sendable {
    var frameRate: Float
    var isHDR: Bool
    /// False when only iCloud has the full video, so shrinking it downloads it first.
    var isLocal: Bool

    var isHighFrameRate: Bool { frameRate >= 48 }

    static let unknown = ShrinkTraits(frameRate: 0, isHDR: false, isLocal: true)

    /// Opens the local file (no network) and reads the video track's nominal frame rate and HDR characteristic.
    /// Only the track metadata is loaded, not the frames. Runs off the main thread.
    static func probe(assetID: String) async -> ShrinkTraits {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return .unknown }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        // The unedited file: same track format, and nothing has to be rendered to answer.
        options.version = .original
        let avAsset: AVAsset? = await withCheckedContinuation { (continuation: CheckedContinuation<AVAsset?, Never>) in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                continuation.resume(returning: avAsset)
            }
        }
        guard let avAsset else {
            return ShrinkTraits(frameRate: 0, isHDR: false, isLocal: false)
        }
        guard let tracks = try? await avAsset.loadTracks(withMediaType: .video), let track = tracks.first else {
            return .unknown
        }
        let frameRate = (try? await track.load(.nominalFrameRate)) ?? 0
        let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
        return ShrinkTraits(frameRate: frameRate, isHDR: characteristics.contains(.containsHDRVideo), isLocal: true)
    }
}

/// How the "All videos" list is ordered.
enum ShrinkSort: String, CaseIterable, Identifiable {
    case savings, size, date, duration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .savings: return "Biggest saving"
        case .size: return "Largest file"
        case .date: return "Newest"
        case .duration: return "Longest"
        }
    }

    var systemImage: String {
        switch self {
        case .savings: return AppTab.shrinkSymbol
        case .size: return "internaldrive"
        case .date: return "calendar"
        case .duration: return "timer"
        }
    }

    func sorted(_ items: [ShrinkVideoItem]) -> [ShrinkVideoItem] {
        switch self {
        case .savings: return items.sorted { $0.estimatedSaving > $1.estimatedSaving }
        case .size: return items.sorted { $0.bytes > $1.bytes }
        case .date: return items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        case .duration: return items.sorted { $0.duration > $1.duration }
        }
    }
}

/// Format segments for the "All videos" list. 60 fps and HDR need `ShrinkTraits`, which are read for the
/// largest videos in the background.
enum ShrinkFilter: String, CaseIterable, Identifiable {
    case all, fourK, highFrameRate, hdr, slowMo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .fourK: return "4K"
        case .highFrameRate: return "60 fps"
        case .hdr: return "HDR"
        case .slowMo: return "Slo-mo"
        }
    }

    var needsTraits: Bool { self == .highFrameRate || self == .hdr }

    func matches(_ item: ShrinkVideoItem, traits: ShrinkTraits?) -> Bool {
        switch self {
        case .all: return true
        case .fourK: return item.is4K
        case .highFrameRate: return item.isSlowMo || traits?.isHighFrameRate == true
        case .hdr: return traits?.isHDR == true
        case .slowMo: return item.isSlowMo
        }
    }
}
