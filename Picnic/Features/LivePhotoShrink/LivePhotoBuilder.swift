import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// Builds the two files of a Live Photo: a still and a QuickTime movie that Photos pairs because they carry the
/// same content identifier.
///
/// - The still keeps every property of its source (EXIF date, GPS, orientation, TIFF, the HDR gain map) and gets
///   the new identifier in Apple's maker note, `{MakerApple}["17"]`.
/// - The movie gets the identifier as the top-level QuickTime metadata item `com.apple.quicktime.content.identifier`
///   and a timed metadata track with one `com.apple.quicktime.still-image-time` sample (an int8, -1) at the moment
///   the still was taken.
///
/// Platform-neutral on purpose (Foundation, AVFoundation, CoreMedia, CoreVideo, ImageIO and VideoToolbox only, no
/// UIKit or Photos): CI compiles this file into a macOS command-line check (`scripts/live-photo-check`) that builds
/// a pair and reads it back.
enum LivePhotoBuilder {
    /// The maker note tag Apple's camera uses for the Live Photo content identifier.
    static let makerAppleContentIdentifierKey = "17"
    static let contentIdentifierIdentifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.content.identifier")
    static let stillImageTimeIdentifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.still-image-time")
    static let defaultStillQuality = 0.8

    enum StillFormat: String, Sendable {
        case heic, jpeg

        var typeIdentifier: CFString {
            (self == .heic ? UTType.heic : UTType.jpeg).identifier as CFString
        }

        var fileExtension: String { self == .heic ? "heic" : "jpg" }
    }

    enum BuildError: LocalizedError, Equatable {
        case unreadableImage
        case cannotEncodeImage
        case identifierNotWritten
        case noVideoTrack
        case cannotRead(String)
        case cannotWrite(String)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .unreadableImage: return "Couldn't read the photo."
            case .cannotEncodeImage: return "Couldn't compress the photo."
            case .identifierNotWritten: return "Couldn't pair the photo with its motion."
            case .noVideoTrack: return "This Live Photo has no motion to keep."
            case let .cannotRead(message): return "Couldn't read the motion: \(message)"
            case let .cannotWrite(message): return "Couldn't compress the motion: \(message)"
            case .cancelled: return "Cancelled."
            }
        }
    }

    struct StillOutput: Sendable {
        let url: URL
        let format: StillFormat
        let bytes: Int64
    }

    struct VideoOutput: Sendable {
        let url: URL
        let bytes: Int64
        let codec: String
        let stillTime: CMTime
        let bitrate: Int
    }

    /// A still-image-time sample read back from a movie.
    struct StillImageTimeMarker: Sendable {
        let time: CMTime
        let value: Int?
    }

    /// Set from any thread to stop a running `writeVideo`.
    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        init() {}

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    static func newContentIdentifier() -> String {
        UUID().uuidString
    }

    static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Still

    /// Re-encodes the image at `source` into `directory/baseName.heic` (or `.jpg` if HEIC can't be written or
    /// doesn't keep the identifier), with all of the source's properties and `contentIdentifier` in the maker note.
    /// The identifier is read back before returning, so a file that wouldn't pair is never handed out.
    static func writeStill(
        from source: URL,
        to directory: URL,
        baseName: String,
        contentIdentifier: String,
        quality: Double = defaultStillQuality,
        formats: [StillFormat] = [.heic, .jpeg]
    ) throws -> StillOutput {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(imageSource) > 0
        else { throw BuildError.unreadableImage }
        let index = CGImageSourceGetPrimaryImageIndex(imageSource)
        var lastError = BuildError.cannotEncodeImage
        for format in formats {
            let url = directory.appendingPathComponent(baseName).appendingPathExtension(format.fileExtension)
            try? FileManager.default.removeItem(at: url)
            do {
                try encodeStill(imageSource, index: index, format: format, to: url, contentIdentifier: contentIdentifier, quality: quality)
            } catch let error as BuildError {
                lastError = error
                try? FileManager.default.removeItem(at: url)
                continue
            }
            guard stillContentIdentifier(at: url) == contentIdentifier else {
                lastError = .identifierNotWritten
                try? FileManager.default.removeItem(at: url)
                continue
            }
            return StillOutput(url: url, format: format, bytes: fileSize(at: url))
        }
        throw lastError
    }

    /// The properties to write: the source's own (so EXIF, GPS, TIFF and orientation stay), the maker note with the
    /// new identifier, and the compression quality.
    static func stillProperties(of source: CGImageSource, index: Int, contentIdentifier: String, quality: Double) -> [CFString: Any] {
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]) ?? [:]
        var makerNote = (properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any]) ?? [:]
        makerNote[makerAppleContentIdentifierKey] = contentIdentifier
        properties[kCGImagePropertyMakerAppleDictionary] = makerNote
        properties[kCGImageDestinationLossyCompressionQuality] = min(1, max(0, quality))
        properties.removeValue(forKey: kCGImagePropertyFileSize)
        return properties
    }

    private static func encodeStill(
        _ source: CGImageSource,
        index: Int,
        format: StillFormat,
        to url: URL,
        contentIdentifier: String,
        quality: Double
    ) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.typeIdentifier, 1, nil) else {
            throw BuildError.cannotEncodeImage
        }
        let properties = stillProperties(of: source, index: index, contentIdentifier: contentIdentifier, quality: quality)
        CGImageDestinationAddImageFromSource(destination, source, index, properties as CFDictionary)
        // The HDR gain map lives beside the image, not in it; without it an HDR photo would look flat.
        if let gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeHDRGainMap) {
            CGImageDestinationAddAuxiliaryDataInfo(destination, kCGImageAuxiliaryDataTypeHDRGainMap, gainMap)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw BuildError.cannotEncodeImage
        }
    }

    /// `{MakerApple}["17"]` of the image at `url`, if any.
    static func stillContentIdentifier(at url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let makerNote = properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any]
        else { return nil }
        if let string = makerNote[makerAppleContentIdentifierKey] as? String { return string }
        if let data = makerNote[makerAppleContentIdentifierKey] as? Data { return String(data: data, encoding: .utf8) }
        return nil
    }

    // MARK: Movie

    /// The top-level item that pairs the movie with its still.
    static func contentIdentifierItem(_ identifier: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = contentIdentifierIdentifier
        item.value = identifier as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    static func stillImageTimeItem() -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = stillImageTimeIdentifier
        item.value = NSNumber(value: Int8(-1))
        item.dataType = kCMMetadataBaseDataType_SInt8 as String
        return item
    }

    /// A writer input for the timed still-image-time track, with the adaptor that appends to it.
    static func stillImageTimeInput() throws -> (AVAssetWriterInput, AVAssetWriterInputMetadataAdaptor) {
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: stillImageTimeIdentifier.rawValue,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8 as String,
        ]
        var description: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray,
            formatDescriptionOut: &description
        )
        guard status == noErr, let description else {
            throw BuildError.cannotWrite("no metadata format (\(status))")
        }
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        input.expectsMediaDataInRealTime = false
        return (input, AVAssetWriterInputMetadataAdaptor(assetWriterInput: input))
    }

    /// The time of the movie's still-image-time sample (where the still was taken), if it has one.
    static func stillImageTime(in asset: AVAsset) async -> CMTime? {
        await stillImageTimeMarker(in: asset)?.time
    }

    static func stillImageTimeMarker(in asset: AVAsset) async -> StillImageTimeMarker? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .metadata) else { return nil }
        for track in tracks {
            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            let carriesMarker = descriptions.contains { description in
                let identifiers = (CMMetadataFormatDescriptionGetIdentifiers(description) as? [String]) ?? []
                return identifiers.contains(stillImageTimeIdentifier.rawValue)
            }
            guard carriesMarker, let reader = try? AVAssetReader(asset: asset) else { continue }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
            guard reader.startReading() else { continue }
            defer { reader.cancelReading() }
            while let group = adaptor.nextTimedMetadataGroup() {
                guard let item = group.items.first(where: { $0.identifier == stillImageTimeIdentifier }) else { continue }
                let loaded: (NSCopying & NSObjectProtocol)? = (try? await item.load(.value)) ?? nil
                return StillImageTimeMarker(time: group.timeRange.start, value: (loaded as? NSNumber)?.intValue)
            }
        }
        return nil
    }

    /// The movie's top-level content identifier, if any.
    static func videoContentIdentifier(of asset: AVAsset) async -> String? {
        guard let items = try? await asset.load(.metadata) else { return nil }
        for item in items where item.identifier == contentIdentifierIdentifier {
            let loaded: (NSCopying & NSObjectProtocol)? = (try? await item.load(.value)) ?? nil
            if let string = loaded as? String { return string }
            if let data = loaded as? Data, let string = String(data: data, encoding: .utf8) { return string }
        }
        return nil
    }

    /// The bitrate for the rebuilt motion: about 0.04 bits per pixel per frame for HEVC (≈ 3.3 Mbit/s for the usual
    /// 1920×1440 at 30 fps), between 1 and 4 Mbit/s, and never more than 60% of the source's.
    static func targetBitrate(width: Int, height: Int, frameRate: Float, sourceBitrate: Float, hevc: Bool) -> Int {
        let fps = Double(frameRate > 0 ? frameRate : 30)
        var bits = Double(max(1, width) * max(1, height)) * fps * 0.04
        bits = min(4_000_000, max(1_000_000, bits))
        if !hevc { bits *= 1.5 }
        if sourceBitrate > 0 {
            bits = min(bits, Double(sourceBitrate) * 0.6)
        }
        return max(250_000, Int(bits))
    }

    /// Re-encodes the first video track of `source` to HEVC (H.264 if the device can't write HEVC) at
    /// `targetBitrate`, passes the audio through untouched, and writes `metadata` plus the content identifier and the
    /// still-image-time track at `stillTime` (the middle of the clip when nil).
    static func writeVideo(
        from source: AVAsset,
        to url: URL,
        contentIdentifier: String,
        stillTime knownStillTime: CMTime?,
        metadata: [AVMetadataItem] = [],
        cancel: CancelFlag? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoOutput {
        let videoTracks: [AVAssetTrack]
        do {
            videoTracks = try await source.loadTracks(withMediaType: .video)
        } catch {
            throw BuildError.cannotRead(error.localizedDescription)
        }
        guard let videoTrack = videoTracks.first else { throw BuildError.noVideoTrack }
        let naturalSize: CGSize
        let transform: CGAffineTransform
        let frameRate: Float
        let dataRate: Float
        let timeRange: CMTimeRange
        let formats: [CMFormatDescription]
        do {
            (naturalSize, transform, frameRate) = try await videoTrack.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            (dataRate, timeRange, formats) = try await videoTrack.load(.estimatedDataRate, .timeRange, .formatDescriptions)
        } catch {
            throw BuildError.cannotRead(error.localizedDescription)
        }
        let audioTrack = (try? await source.loadTracks(withMediaType: .audio))?.first
        var audioFormat: CMFormatDescription?
        if let audioTrack, let descriptions = try? await audioTrack.load(.formatDescriptions) {
            audioFormat = descriptions.first
        }

        let start = timeRange.start.isValid ? timeRange.start : .zero
        let duration = timeRange.duration.isValid && timeRange.duration.seconds > 0 ? timeRange.duration : CMTime(seconds: 3, preferredTimescale: 600)
        var stillTime = knownStillTime ?? CMTimeAdd(start, CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2))
        if !stillTime.isValid || stillTime < start || stillTime > CMTimeAdd(start, duration) {
            stillTime = CMTimeAdd(start, CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2))
        }

        let width = max(2, Int(abs(naturalSize.width).rounded()) / 2 * 2)
        let height = max(2, Int(abs(naturalSize.height).rounded()) / 2 * 2)
        let color = ColorInfo(formats.first)

        try? FileManager.default.removeItem(at: url)
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        } catch {
            throw BuildError.cannotWrite(error.localizedDescription)
        }
        var codec = AVVideoCodecType.hevc
        var bitrate = targetBitrate(width: width, height: height, frameRate: frameRate, sourceBitrate: dataRate, hevc: true)
        var settings = videoSettings(codec: codec, width: width, height: height, bitrate: bitrate, frameRate: frameRate, color: color)
        if !writer.canApply(outputSettings: settings, forMediaType: .video) {
            codec = .h264
            bitrate = targetBitrate(width: width, height: height, frameRate: frameRate, sourceBitrate: dataRate, hevc: false)
            settings = videoSettings(codec: codec, width: width, height: height, bitrate: bitrate, frameRate: frameRate, color: color)
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
                throw BuildError.cannotWrite("no video encoder")
            }
        }
        // 10-bit HEVC keeps HDR motion HDR; H.264 here is always 8-bit.
        let tenBit = codec == .hevc && color.isHDR
        let pixelFormat = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        let keptMetadata = metadata.filter { $0.identifier != contentIdentifierIdentifier && $0.identifier != stillImageTimeIdentifier }
        writer.metadata = keptMetadata + [contentIdentifierItem(contentIdentifier)]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.transform = transform
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw BuildError.cannotWrite("video input") }
        writer.add(videoInput)

        // The audio is copied as is (it's tiny). Only added when it can be written, because an output that's read
        // but never drained stalls the reader.
        var audioInput: AVAssetWriterInput?
        if audioTrack != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormat)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: source)
        } catch {
            throw BuildError.cannotRead(error.localizedDescription)
        }
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw BuildError.cannotRead("video track") }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack, audioInput != nil {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }
        // Added to the writer but with nothing to feed it: finished as soon as writing starts.
        let unfedAudioInput: AVAssetWriterInput? = audioOutput == nil ? audioInput : nil
        if unfedAudioInput != nil {
            audioInput = nil
        }

        let (metadataInput, metadataAdaptor) = try stillImageTimeInput()
        guard writer.canAdd(metadataInput) else { throw BuildError.cannotWrite("metadata track") }
        writer.add(metadataInput)

        guard writer.startWriting() else {
            throw BuildError.cannotWrite(writer.error?.localizedDescription ?? "the writer didn't start")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw BuildError.cannotRead(reader.error?.localizedDescription ?? "the reader didn't start")
        }
        writer.startSession(atSourceTime: start)
        unfedAudioInput?.markAsFinished()

        let marker = AVTimedMetadataGroup(
            items: [stillImageTimeItem()],
            timeRange: CMTimeRange(start: stillTime, duration: CMTime(value: 1, timescale: 100))
        )
        guard metadataAdaptor.append(marker) else {
            reader.cancelReading()
            writer.cancelWriting()
            throw BuildError.cannotWrite(writer.error?.localizedDescription ?? "the still-image-time marker")
        }
        metadataInput.markAsFinished()

        let transfer = Transfer(count: audioInput == nil ? 1 : 2, cancel: cancel)
        let durationSeconds = duration.seconds
        let startSeconds = start.seconds
        let outcome = await transfer.run { transfer in
            transfer.pump(videoOutput, into: videoInput, label: "picnic.live.video") { time in
                guard durationSeconds > 0 else { return }
                progress?(min(1, max(0, (time.seconds - startSeconds) / durationSeconds)))
            }
            if let audioInput, let audioOutput {
                transfer.pump(audioOutput, into: audioInput, label: "picnic.live.audio", onSample: nil)
            }
        }

        switch outcome {
        case .cancelled:
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw BuildError.cancelled
        case .failed:
            let message = writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "the encoder stopped"
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw BuildError.cannotWrite(message)
        case .finished:
            break
        }
        if reader.status == .failed {
            let message = reader.error?.localizedDescription ?? "the reader stopped"
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw BuildError.cannotRead(message)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else {
            let message = writer.error?.localizedDescription ?? "the movie wasn't finished"
            try? FileManager.default.removeItem(at: url)
            throw BuildError.cannotWrite(message)
        }
        progress?(1)
        return VideoOutput(url: url, bytes: fileSize(at: url), codec: codec.rawValue, stillTime: stillTime, bitrate: bitrate)
    }

    static func videoSettings(codec: AVVideoCodecType, width: Int, height: Int, bitrate: Int, frameRate: Float, color: ColorInfo) -> [String: Any] {
        var compression: [String: Any] = [AVVideoAverageBitRateKey: bitrate]
        if frameRate > 0 {
            compression[AVVideoExpectedSourceFrameRateKey] = Int(frameRate.rounded())
        }
        if codec == .hevc {
            compression[AVVideoProfileLevelKey] = (color.isHDR ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
        } else {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
        if let properties = color.properties(allowHDR: codec == .hevc) {
            settings[AVVideoColorPropertiesKey] = properties
        }
        return settings
    }

    /// The source track's color tags, carried over so colors (and HLG/PQ) look the same after re-encoding.
    struct ColorInfo {
        var primaries: String?
        var transfer: String?
        var matrix: String?

        init(_ description: CMFormatDescription?) {
            guard let description else { return }
            primaries = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
            transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            matrix = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String
        }

        var isHDR: Bool {
            transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
                || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
        }

        func properties(allowHDR: Bool) -> [String: String]? {
            if let primaries, let transfer, let matrix, allowHDR || !isHDR {
                return [
                    AVVideoColorPrimariesKey: primaries,
                    AVVideoTransferFunctionKey: transfer,
                    AVVideoYCbCrMatrixKey: matrix,
                ]
            }
            return [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ]
        }
    }
}

/// Moves samples from reader outputs to writer inputs, each on its own queue, and finishes once every track is done,
/// one of them fails, or the cancel flag is set. Whichever comes first resumes the wait exactly once.
private final class Transfer: @unchecked Sendable {
    enum Outcome {
        case finished, failed, cancelled
    }

    private let lock = NSLock()
    private var remaining: Int
    private var done = false
    private var continuation: CheckedContinuation<Outcome, Never>?
    private let cancel: LivePhotoBuilder.CancelFlag?

    init(count: Int, cancel: LivePhotoBuilder.CancelFlag?) {
        remaining = count
        self.cancel = cancel
    }

    func run(_ start: (Transfer) -> Void) async -> Outcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            start(self)
        }
    }

    private var isDone: Bool {
        lock.lock()
        defer { lock.unlock() }
        return done
    }

    private func finish(_ outcome: Outcome) {
        lock.lock()
        var resume: CheckedContinuation<Outcome, Never>?
        if !done {
            if outcome == .finished {
                remaining -= 1
                if remaining <= 0 {
                    done = true
                    resume = continuation
                }
            } else {
                done = true
                resume = continuation
            }
        }
        if resume != nil { continuation = nil }
        lock.unlock()
        resume?.resume(returning: outcome)
    }

    func pump(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, label: String, onSample: ((CMTime) -> Void)?) {
        let queue = DispatchQueue(label: label)
        input.requestMediaDataWhenReady(on: queue) { [self] in
            while input.isReadyForMoreMediaData {
                if isDone { return }
                if cancel?.isCancelled == true {
                    finish(.cancelled)
                    return
                }
                guard let buffer = output.copyNextSampleBuffer() else {
                    input.markAsFinished()
                    finish(.finished)
                    return
                }
                onSample?(CMSampleBufferGetPresentationTimeStamp(buffer))
                if !input.append(buffer) {
                    finish(.failed)
                    return
                }
            }
        }
    }
}
