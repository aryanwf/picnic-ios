import CoreLocation
import Foundation
import ImageIO
import OSLog
import Photos
import UniformTypeIdentifiers

let flattenLog = Logger(subsystem: "com.aryanwf.picnic", category: "Flatten")

/// Where one photo is in a run.
enum FlattenPhase: Equatable {
    case preparing
    /// Downloading the edit from iCloud, 0...1.
    case downloading(Double)
    case saving
}

/// Why one photo was left as it was. In every case the original is untouched.
enum FlattenFailure: LocalizedError, Equatable {
    case missing
    case noLongerEdited
    case notEnoughSpace(needed: Int64, available: Int64)
    case downloadFailed(String)
    case unreadable
    case saveFailed(String)
    case copyNotFound

    var errorDescription: String? {
        switch self {
        case .missing:
            return "This photo is no longer in your library."
        case .noLongerEdited:
            return "This photo isn't edited anymore, so there's nothing to keep."
        case let .notEnoughSpace(needed, available):
            return "Not enough free space: this needs about \(ByteFormatter.string(needed)) and \(ByteFormatter.string(available)) is free."
        case let .downloadFailed(message):
            return "Couldn't get the edit from iCloud: \(message)"
        case .unreadable:
            return "The edited version couldn't be read, so the original was left alone."
        case let .saveFailed(message):
            return "Couldn't save the edit: \(message)"
        case .copyNotFound:
            return "Photos didn't confirm the new copy, so the original was left alone."
        }
    }

    /// Stops the rest of the run: nothing after this one would fit either.
    var stopsRun: Bool {
        if case .notEnoughSpace = self { return true }
        return false
    }
}

/// A saved edit.
struct FlattenSaved: Sendable {
    let copyID: String
    let copyBytes: Int64
}

/// Saves the rendered edit of a photo as a new asset. It never deletes anything: the caller sends the original
/// to Picnic's Archive, and only emptying the Archive (with the system confirmation) removes it.
@MainActor
enum FlattenService {
    /// Headroom kept free on top of what a save needs.
    static let spaceMargin: Int64 = 200_000_000
    /// Used when the edit's size can't be read.
    static let fallbackEditBytes: Int64 = 25_000_000

    /// Free space for things the user asked for (nil if the system doesn't say).
    static func availableCapacity() -> Int64? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }

    /// Space one save needs: the temporary file, the copy Photos imports from it, and `spaceMargin`.
    static func requiredSpace(editBytes: Int64?) -> Int64 {
        max(editBytes ?? fallbackEditBytes, 1) * 2 + spaceMargin
    }

    /// Rough space a whole run needs at its peak (one photo at a time, so the largest edit plus the margin).
    static func requiredSpace(for items: [EditedPhotoItem]) -> Int64 {
        requiredSpace(editBytes: items.compactMap(\.editBytes).max())
    }

    static func flatten(_ item: EditedPhotoItem, onPhase: @escaping (FlattenPhase) -> Void) async -> Result<FlattenSaved, FlattenFailure> {
        onPhase(.preparing)
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
            return .failure(.missing)
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard asset.hasAdjustments,
              resources.contains(where: { $0.type == .adjustmentData }),
              let render = resources.first(where: { $0.type == .fullSizePhoto }) else {
            return .failure(.noLongerEdited)
        }

        let editBytes = FlattenResources.fileSize(of: render) ?? item.editBytes
        let needed = requiredSpace(editBytes: editBytes)
        if let available = availableCapacity(), available < needed {
            return .failure(.notEnoughSpace(needed: needed, available: available))
        }

        let type = UTType(render.uniformTypeIdentifier)
        let ext = type?.preferredFilenameExtension
            ?? (render.originalFilename as NSString).pathExtension.nilIfEmpty
            ?? "jpeg"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(FlattenResources.filePrefix + UUID().uuidString)
            .appendingPathExtension(ext)
        defer { try? FileManager.default.removeItem(at: url) }

        if let message = await write(render, to: url, onProgress: { onPhase(.downloading($0)) }) {
            return .failure(.downloadFailed(message))
        }
        guard isReadableImage(at: url) else { return .failure(.unreadable) }
        let copyBytes = fileSize(at: url)

        onPhase(.saving)
        let name = filename(for: asset, resources: resources, ext: ext)
        let copyID: String?
        do {
            copyID = try await saveCopy(at: url, filename: name, uti: render.uniformTypeIdentifier, like: asset)
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }
        guard let copyID, PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject != nil else {
            return .failure(.copyNotFound)
        }
        return .success(FlattenSaved(copyID: copyID, copyBytes: copyBytes))
    }

    /// Writes the resource to `url`, downloading it from iCloud if needed. Returns an error message, or nil.
    private static func write(_ resource: PHAssetResource, to url: URL, onProgress: @escaping (Double) -> Void) async -> String? {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { value in
            DispatchQueue.main.async { onProgress(value) }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let once = FlattenResumeOnce(continuation)
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                once.resume(error?.localizedDescription)
            }
        }
    }

    private static func isReadableImage(at url: URL) -> Bool {
        guard fileSize(at: url) > 0, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// "Picnic-Edit-IMG_1234.jpeg", from the original's own name.
    private static func filename(for asset: PHAsset, resources: [PHAssetResource], ext: String) -> String {
        let originalName = resources.first(where: { $0.type == .photo })?.originalFilename ?? "Photo"
        let base = (originalName as NSString).deletingPathExtension
        return FlattenResources.filePrefix + (base.isEmpty ? "Photo" : base) + "." + ext
    }

    /// Saves the file as a new photo with the original's date, location, favorite and hidden state, in the same
    /// albums. A change block is all or nothing, so if an album sinks the save, it's saved without albums and
    /// then added to each album on its own.
    private static func saveCopy(at url: URL, filename: String, uti: String, like original: PHAsset) async throws -> String? {
        let attributes = FlattenCopyAttributes(original)
        let albums = editableAlbums(containing: original)
        do {
            return try await createCopy(at: url, filename: filename, uti: uti, attributes: attributes, albums: albums)
        } catch {
            guard !albums.isEmpty else { throw error }
            flattenLog.error("Saving into \(albums.count) album(s) failed (\(error.localizedDescription, privacy: .public)), saving without albums")
            let copyID = try await createCopy(at: url, filename: filename, uti: uti, attributes: attributes, albums: [])
            if let copyID {
                await addToAlbums(copyID, albums: albums)
            }
            return copyID
        }
    }

    private static func editableAlbums(containing asset: PHAsset) -> [PHAssetCollection] {
        let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var albums: [PHAssetCollection] = []
        collections.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                albums.append(collection)
            }
        }
        return albums
    }

    private static func createCopy(
        at url: URL,
        filename: String,
        uti: String,
        attributes: FlattenCopyAttributes,
        albums: [PHAssetCollection]
    ) async throws -> String? {
        let created = FlattenCreatedID()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = filename
            options.uniformTypeIdentifier = uti
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: url, options: options)
            attributes.apply(to: request)
            guard let placeholder = request.placeholderForCreatedAsset else { return }
            created.value = placeholder.localIdentifier
            for album in albums {
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
            }
        }
        return created.value
    }

    private static func addToAlbums(_ copyID: String, albums: [PHAssetCollection]) async {
        guard let copy = PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject else { return }
        for album in albums {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([copy] as NSArray)
                }
            } catch {
                flattenLog.error("Couldn't add the copy to an album: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// What a saved edit takes over from its original in Photos.
private struct FlattenCopyAttributes: @unchecked Sendable {
    let creationDate: Date?
    let location: CLLocation?
    let isFavorite: Bool
    let isHidden: Bool

    init(_ original: PHAsset) {
        creationDate = original.creationDate
        location = original.location
        isFavorite = original.isFavorite
        isHidden = original.isHidden
    }

    func apply(to request: PHAssetChangeRequest) {
        request.creationDate = creationDate
        request.location = location
        request.isFavorite = isFavorite
        request.isHidden = isHidden
    }
}

/// Carries the placeholder ID out of the change block, which runs on Photos' own queue.
private final class FlattenCreatedID: @unchecked Sendable {
    var value: String?
}

/// Resumes a continuation exactly once.
private final class FlattenResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: String?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
