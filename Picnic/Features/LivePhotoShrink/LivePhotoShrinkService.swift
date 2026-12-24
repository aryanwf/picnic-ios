import AVFoundation
import CoreLocation
import Foundation
import OSLog
import Photos
import SwiftData
import UniformTypeIdentifiers

let liveShrinkLog = Logger(subsystem: "com.aryanwf.picnic", category: "LivePhotoShrink")

/// A copy built in a temporary folder and not yet in Photos, so it can be previewed first. Call `discard` when done.
struct LivePhotoShrinkResult: Sendable {
    let item: LivePhotoItem
    let mode: LivePhotoShrinkMode
    let directory: URL
    /// The still to save: the original file itself for Still only, the re-encoded one for Keep motion.
    let stillURL: URL
    let stillTypeIdentifier: String
    /// The rebuilt motion (Keep motion only).
    let movieURL: URL?
    /// The still as it is in Photos now, for the before/after preview.
    let sourceStillURL: URL
    let contentIdentifier: String?
    let copyBytes: Int64

    var originalBytes: Int64 { item.bytes }
    var savedBytes: Int64 { max(0, item.bytes - copyBytes) }
    var stillBytes: Int64 { LivePhotoBuilder.fileSize(at: stillURL) }
    var movieBytes: Int64 { movieURL.map { LivePhotoBuilder.fileSize(at: $0) } ?? 0 }

    func discard() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Reads Live Photo resources and saves copies. Like `VideoShrinkService`, a copy takes the original's date, full
/// location, favorite and hidden state, and joins its albums.
enum LivePhotoShrinkService {
    /// The still a copy starts from (the edited render when there is one) and the motion.
    struct Sources {
        let still: PHAssetResource
        let motion: PHAssetResource
    }

    static func sources(of asset: PHAsset) -> Sources? {
        let resources = PHAssetResource.assetResources(for: asset)
        let still = resources.first { $0.type == .fullSizePhoto } ?? resources.first { $0.type == .photo }
        let motion = resources.first { $0.type == .fullSizePairedVideo } ?? resources.first { $0.type == .pairedVideo }
        guard let still, let motion else { return nil }
        return Sources(still: still, motion: motion)
    }

    static func fileExtension(for typeIdentifier: String, fallback: String) -> String {
        UTType(typeIdentifier)?.preferredFilenameExtension ?? fallback
    }

    /// Space a shrink needs: the temporary files, the copy Photos imports from them, and the usual margin.
    static func requiredSpace(for item: LivePhotoItem, mode: LivePhotoShrinkMode) -> Int64 {
        let estimate = max(mode.estimatedBytes(for: item), 1)
        switch mode {
        case .stillOnly:
            return item.stillBytes + estimate + VideoShrinkService.spaceMargin
        case .keepMotion:
            return item.stillBytes + item.motionBytes + estimate * 2 + VideoShrinkService.spaceMargin
        }
    }

    /// Writes `resource` to `url`, downloading it from iCloud if needed. `progress` (0...1) arrives on the main
    /// thread. `handle` cancels the request.
    @MainActor
    static func write(_ resource: PHAssetResource, to url: URL, handle: ShrinkHandle, progress: @escaping (Double) -> Void) async throws {
        if handle.isCancelled { throw LivePhotoBuilder.BuildError.cancelled }
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw ResourceError.cannotCreateFile
        }
        let sink = try ChunkSink(url: url)
        let request = ResourceRequest()
        handle.cancelHandler = { request.cancel() }
        defer { handle.cancelHandler = nil }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { value in
            DispatchQueue.main.async { progress(value) }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            request.start(continuation) {
                PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                    sink.write(data)
                } completionHandler: { error in
                    let writeError = sink.close()
                    if let error {
                        request.finish(throwing: error)
                    } else if let writeError {
                        request.finish(throwing: writeError)
                    } else {
                        request.finish(throwing: nil)
                    }
                }
            }
        }
        if handle.isCancelled { throw LivePhotoBuilder.BuildError.cancelled }
    }

    /// Saves the copy in `result` as a new asset: one `.photo` resource for Still only, `.photo` plus `.pairedVideo`
    /// (which Photos joins into a Live Photo because they share a content identifier) for Keep motion.
    ///
    /// A Photos change block is all or nothing, so if adding to an album sinks the save, the copy is saved again
    /// without albums, then added to each album on its own.
    static func saveCopy(_ result: LivePhotoShrinkResult, like original: PHAsset) async throws -> String? {
        let attributes = ShrinkCopyAttributes(original)
        let albums = VideoShrinkService.editableAlbums(containing: original)
        do {
            return try await createCopy(result, attributes: attributes, albums: albums)
        } catch {
            guard !albums.isEmpty else { throw error }
            liveShrinkLog.error("Saving the copy into \(albums.count) album(s) failed (\(error.localizedDescription, privacy: .public)), saving without albums")
            let copyID = try await createCopy(result, attributes: attributes, albums: [])
            if let copyID {
                await addToAlbums(copyID, albums: albums)
            }
            return copyID
        }
    }

    private static func createCopy(_ result: LivePhotoShrinkResult, attributes: ShrinkCopyAttributes, albums: [PHAssetCollection]) async throws -> String? {
        let created = LiveCreatedIdentifier()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let photoOptions = PHAssetResourceCreationOptions()
            photoOptions.originalFilename = result.stillURL.lastPathComponent
            photoOptions.uniformTypeIdentifier = result.stillTypeIdentifier
            request.addResource(with: .photo, fileURL: result.stillURL, options: photoOptions)
            if let movieURL = result.movieURL {
                let movieOptions = PHAssetResourceCreationOptions()
                movieOptions.originalFilename = movieURL.lastPathComponent
                movieOptions.uniformTypeIdentifier = UTType.quickTimeMovie.identifier
                request.addResource(with: .pairedVideo, fileURL: movieURL, options: movieOptions)
            }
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
                liveShrinkLog.error("Couldn't add the copy to an album: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    enum ResourceError: LocalizedError {
        case cannotCreateFile

        var errorDescription: String? { "Couldn't make a temporary file." }
    }
}

/// The Live Photo counterpart of `ShrinkPipeline`: builds a copy (so it can be previewed), then saves it. The batch
/// queue does both in one go through `shrink`; the detail screen calls `build` and `save` separately. Recording goes
/// through `ShrinkPipeline.record`, so the copy is kept and linked and the original counts as reviewed.
@MainActor
enum LivePhotoShrinkPipeline {
    static func shrink(
        item: LivePhotoItem,
        mode: LivePhotoShrinkMode,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<ShrinkOutcome, ShrinkFailure> {
        switch await build(item: item, mode: mode, handle: handle, onPhase: onPhase) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let result):
            let outcome = await save(result, handle: handle, onPhase: onPhase)
            result.discard()
            return outcome
        }
    }

    /// Checks free space, writes the still (and for Keep motion the motion) to a temporary folder, downloading from
    /// iCloud if needed, and for Keep motion rebuilds both with one new content identifier.
    static func build(
        item: LivePhotoItem,
        mode: LivePhotoShrinkMode,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<LivePhotoShrinkResult, ShrinkFailure> {
        onPhase(.preparing)
        if handle.isCancelled { return .failure(.cancelled) }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
            return .failure(.exportFailed("This Live Photo is no longer in your library."))
        }
        guard let sources = LivePhotoShrinkService.sources(of: asset) else {
            return .failure(.exportFailed("This photo has no motion to shrink."))
        }
        let needed = LivePhotoShrinkService.requiredSpace(for: item, mode: mode)
        if let available = VideoShrinkService.availableCapacity(), available < needed {
            return .failure(.notEnoughSpace(needed: needed, available: available))
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LiveShrink-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .failure(.exportFailed("Couldn't make room for the copy."))
        }
        let baseName = LivePhotoShrinkCopy.filePrefix + UUID().uuidString
        let result: Result<LivePhotoShrinkResult, ShrinkFailure>
        switch mode {
        case .stillOnly:
            result = await buildStillOnly(item: item, sources: sources, directory: directory, baseName: baseName, handle: handle, onPhase: onPhase)
        case .keepMotion:
            result = await buildKeepMotion(item: item, asset: asset, sources: sources, directory: directory, baseName: baseName, handle: handle, onPhase: onPhase)
        }
        if case .failure = result {
            try? FileManager.default.removeItem(at: directory)
        }
        return result
    }

    private static func buildStillOnly(
        item: LivePhotoItem,
        sources: LivePhotoShrinkService.Sources,
        directory: URL,
        baseName: String,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<LivePhotoShrinkResult, ShrinkFailure> {
        let type = sources.still.uniformTypeIdentifier
        let url = directory.appendingPathComponent(baseName)
            .appendingPathExtension(LivePhotoShrinkService.fileExtension(for: type, fallback: "heic"))
        do {
            try await LivePhotoShrinkService.write(sources.still, to: url, handle: handle) { value in
                onPhase(.downloading(value))
            }
        } catch {
            return .failure(failure(for: error, handle: handle))
        }
        let bytes = LivePhotoBuilder.fileSize(at: url)
        guard bytes > 0 else { return .failure(.exportFailed("Couldn't read the photo.")) }
        if item.bytes > 0 && bytes >= item.bytes { return .failure(.exportFailed(notSmallerMessage)) }
        return .success(LivePhotoShrinkResult(
            item: item,
            mode: .stillOnly,
            directory: directory,
            stillURL: url,
            stillTypeIdentifier: type,
            movieURL: nil,
            sourceStillURL: url,
            contentIdentifier: nil,
            copyBytes: bytes
        ))
    }

    private static func buildKeepMotion(
        item: LivePhotoItem,
        asset: PHAsset,
        sources: LivePhotoShrinkService.Sources,
        directory: URL,
        baseName: String,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<LivePhotoShrinkResult, ShrinkFailure> {
        let stillType = sources.still.uniformTypeIdentifier
        let sourceStill = directory.appendingPathComponent("source-still")
            .appendingPathExtension(LivePhotoShrinkService.fileExtension(for: stillType, fallback: "heic"))
        let sourceMotion = directory.appendingPathComponent("source-motion.mov")

        // Downloads take the first fifth of the progress bar, split by file size.
        let stillShare = item.stillBytes + item.motionBytes > 0
            ? Double(item.stillBytes) / Double(item.stillBytes + item.motionBytes)
            : 0.5
        do {
            try await LivePhotoShrinkService.write(sources.still, to: sourceStill, handle: handle) { value in
                onPhase(.downloading(value * stillShare))
            }
            try await LivePhotoShrinkService.write(sources.motion, to: sourceMotion, handle: handle) { value in
                onPhase(.downloading(stillShare + value * (1 - stillShare)))
            }
        } catch {
            return .failure(failure(for: error, handle: handle))
        }
        if handle.isCancelled { return .failure(.cancelled) }

        onPhase(.exporting(0))
        let identifier = LivePhotoBuilder.newContentIdentifier()
        let still: LivePhotoBuilder.StillOutput
        do {
            still = try await Task.detached(priority: .userInitiated) {
                try LivePhotoBuilder.writeStill(from: sourceStill, to: directory, baseName: baseName, contentIdentifier: identifier)
            }.value
        } catch {
            return .failure(failure(for: error, handle: handle))
        }
        if handle.isCancelled { return .failure(.cancelled) }
        onPhase(.exporting(0.15))

        let motionAsset = AVURLAsset(url: sourceMotion)
        let entries = await ShrinkMetadata.entries(of: motionAsset)
        let library = ShrinkMetadata.Library(creationDate: asset.creationDate, location: asset.location)
        let metadata = ShrinkMetadata.exportItems(from: entries, library: library)
        let stillTime = await LivePhotoBuilder.stillImageTime(in: motionAsset)
        if stillTime == nil {
            liveShrinkLog.notice("No still-image-time in the source motion, using the middle")
        }

        let cancelFlag = LivePhotoBuilder.CancelFlag()
        handle.cancelHandler = { cancelFlag.cancel() }
        defer { handle.cancelHandler = nil }
        if handle.isCancelled { return .failure(.cancelled) }
        let movieURL = directory.appendingPathComponent(baseName).appendingPathExtension("mov")
        let movie: LivePhotoBuilder.VideoOutput
        do {
            movie = try await LivePhotoBuilder.writeVideo(
                from: motionAsset,
                to: movieURL,
                contentIdentifier: identifier,
                stillTime: stillTime,
                metadata: metadata,
                cancel: cancelFlag
            ) { value in
                DispatchQueue.main.async { onPhase(.exporting(0.15 + 0.85 * value)) }
            }
        } catch {
            return .failure(failure(for: error, handle: handle))
        }
        let copyBytes = still.bytes + movie.bytes
        if item.bytes > 0 && copyBytes >= item.bytes { return .failure(.exportFailed(notSmallerMessage)) }
        return .success(LivePhotoShrinkResult(
            item: item,
            mode: .keepMotion,
            directory: directory,
            stillURL: still.url,
            stillTypeIdentifier: still.format.typeIdentifier as String,
            movieURL: movie.url,
            sourceStillURL: sourceStill,
            contentIdentifier: identifier,
            copyBytes: copyBytes
        ))
    }

    /// Adds the built copy to Photos. If Photos turns down a rebuilt pair with a HEIC still, the still is written
    /// again as JPEG with the same identifier and saved once more.
    static func save(
        _ result: LivePhotoShrinkResult,
        handle: ShrinkHandle,
        onPhase: @escaping (ShrinkPhase) -> Void
    ) async -> Result<ShrinkOutcome, ShrinkFailure> {
        if handle.isCancelled { return .failure(.cancelled) }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [result.item.id], options: nil).firstObject else {
            return .failure(.exportFailed("This Live Photo is no longer in your library."))
        }
        onPhase(.saving)
        do {
            let copyID = try await LivePhotoShrinkService.saveCopy(result, like: asset)
            logPairing(copyID, result: result)
            return .success(outcome(for: result, copyID: copyID, copyBytes: result.copyBytes))
        } catch {
            guard result.mode == .keepMotion,
                  let identifier = result.contentIdentifier,
                  let movieURL = result.movieURL,
                  UTType(result.stillTypeIdentifier)?.conforms(to: .heic) == true
            else { return .failure(.saveFailed(error.localizedDescription)) }
            liveShrinkLog.error("Photos turned down the HEIC pair (\(error.localizedDescription, privacy: .public)), trying a JPEG still")
            let baseName = movieURL.deletingPathExtension().lastPathComponent
            let source = result.sourceStillURL
            let directory = result.directory
            guard let jpeg = try? await Task.detached(priority: .userInitiated, operation: {
                try LivePhotoBuilder.writeStill(from: source, to: directory, baseName: baseName, contentIdentifier: identifier, formats: [.jpeg])
            }).value else {
                return .failure(.saveFailed(error.localizedDescription))
            }
            let copyBytes = jpeg.bytes + result.movieBytes
            if copyBytes >= result.item.bytes { return .failure(.exportFailed(notSmallerMessage)) }
            let retry = LivePhotoShrinkResult(
                item: result.item,
                mode: result.mode,
                directory: result.directory,
                stillURL: jpeg.url,
                stillTypeIdentifier: jpeg.format.typeIdentifier as String,
                movieURL: movieURL,
                sourceStillURL: result.sourceStillURL,
                contentIdentifier: identifier,
                copyBytes: copyBytes
            )
            do {
                let copyID = try await LivePhotoShrinkService.saveCopy(retry, like: asset)
                logPairing(copyID, result: retry)
                return .success(outcome(for: retry, copyID: copyID, copyBytes: copyBytes))
            } catch {
                return .failure(.saveFailed(error.localizedDescription))
            }
        }
    }

    private static func outcome(for result: LivePhotoShrinkResult, copyID: String?, copyBytes: Int64) -> ShrinkOutcome {
        ShrinkOutcome(originalID: result.item.id, copyID: copyID, originalBytes: result.item.bytes, copyBytes: copyBytes)
    }

    private static func logPairing(_ copyID: String?, result: LivePhotoShrinkResult) {
        guard result.mode == .keepMotion, let copyID,
              let copy = PHAsset.fetchAssets(withLocalIdentifiers: [copyID], options: nil).firstObject
        else { return }
        if copy.mediaSubtypes.contains(.photoLive) {
            liveShrinkLog.notice("Rebuilt Live Photo saved and paired")
        } else {
            liveShrinkLog.error("Rebuilt copy saved but Photos doesn't list it as a Live Photo")
        }
    }

    static let notSmallerMessage = "The new copy wasn't any smaller, so nothing was saved."

    private static func failure(for error: Error, handle: ShrinkHandle) -> ShrinkFailure {
        if handle.isCancelled { return .cancelled }
        if let build = error as? LivePhotoBuilder.BuildError {
            return build == .cancelled ? .cancelled : .exportFailed(build.errorDescription ?? "Couldn't shrink this Live Photo.")
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain || nsError.domain == "CloudPhotoLibraryErrorDomain" {
            return .exportFailed("Couldn't download this Live Photo from iCloud. Check your connection and try again.")
        }
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError {
            return .exportFailed("The phone ran out of space. Empty the Archive or free some space, then try again.")
        }
        return .exportFailed("Couldn't read this Live Photo: \(error.localizedDescription)")
    }
}

// MARK: - Plumbing

/// Carries the placeholder ID out of the `performChanges` block, which runs on Photos' own queue.
private final class LiveCreatedIdentifier: @unchecked Sendable {
    var value: String?
}

/// Appends downloaded chunks to a file, remembering the first write error (a full disk) instead of crashing.
private final class ChunkSink: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private var error: Error?

    init(url: URL) throws {
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard error == nil, let handle else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            self.error = error
        }
    }

    /// Closes the file and returns the first error, if any.
    func close() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        if let handle {
            do {
                try handle.close()
            } catch {
                if self.error == nil { self.error = error }
            }
        }
        handle = nil
        return error
    }
}

/// One PhotoKit data request: resumes its continuation exactly once, from the completion handler or a cancel,
/// whichever comes first, and cancels the request if a cancel arrives before or after it starts.
private final class ResourceRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var requestID: PHAssetResourceDataRequestID?
    private var cancelled = false

    func start(_ continuation: CheckedContinuation<Void, Error>, request: () -> PHAssetResourceDataRequestID) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: LivePhotoBuilder.BuildError.cancelled)
            return
        }
        self.continuation = continuation
        lock.unlock()
        let id = request()
        lock.lock()
        requestID = id
        let cancelNow = cancelled
        lock.unlock()
        if cancelNow {
            PHAssetResourceManager.default().cancelDataRequest(id)
        }
    }

    func finish(throwing error: Error?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        if let error {
            pending?.resume(throwing: error)
        } else {
            pending?.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let id = requestID
        let pending = continuation
        continuation = nil
        lock.unlock()
        if let id {
            PHAssetResourceManager.default().cancelDataRequest(id)
        }
        pending?.resume(throwing: LivePhotoBuilder.BuildError.cancelled)
    }
}
