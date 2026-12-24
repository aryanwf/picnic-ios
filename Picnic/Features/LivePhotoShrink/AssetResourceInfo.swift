import Foundation
import Photos

/// Reads the undocumented `fileSize` and `locallyAvailable` values of a `PHAssetResource`, only after checking the
/// resource still answers to them, so a future iOS that drops either returns "unknown" instead of crashing on KVC.
enum AssetResourceInfo {
    private static let fileSizeSelector = NSSelectorFromString("fileSize")
    private static let locallyAvailableSelectors = [NSSelectorFromString("locallyAvailable"), NSSelectorFromString("isLocallyAvailable")]

    /// Bytes on disk (or in iCloud), 0 when unknown.
    static func fileSize(of resource: PHAssetResource) -> Int64 {
        guard resource.responds(to: fileSizeSelector) else { return 0 }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    /// Whether the file is on this device; nil when PhotoKit doesn't say.
    static func isLocallyAvailable(_ resource: PHAssetResource) -> Bool? {
        guard locallyAvailableSelectors.contains(where: { resource.responds(to: $0) }) else { return nil }
        return (resource.value(forKey: "locallyAvailable") as? NSNumber)?.boolValue
    }
}
