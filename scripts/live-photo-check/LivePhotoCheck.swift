// Proves that "Keep motion, compress" builds a pair Photos can join into a Live Photo.
//
// Compiled in CI together with the app's own builder and metadata code:
//
//   swiftc -O -parse-as-library -o live-photo-check \
//     Picnic/Features/LivePhotoShrink/LivePhotoBuilder.swift \
//     Picnic/Features/VideoShrink/ShrinkMetadata.swift \
//     scripts/live-photo-check/LivePhotoCheck.swift
//
// It writes an iPhone-like still (EXIF date, GPS, orientation, maker note with an old content identifier) and an
// iPhone-like motion movie (H.264 at a high bitrate, AAC audio, the old identifier, a still-image-time track),
// rebuilds both through LivePhotoBuilder exactly as the app does, reads the results back and exits non-zero unless
// both files carry the same new identifier, the movie has its still-image-time track, and the photo's date, place
// and orientation survived.

import AVFoundation
import CoreGraphics
import CoreLocation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class Checker: @unchecked Sendable {
    private(set) var failures: [String] = []
    private(set) var warnings: [String] = []
    private(set) var lines: [String] = []

    func log(_ line: String) {
        print(line)
        lines.append(line)
    }

    func check(_ condition: Bool, _ label: String, _ detail: String = "") {
        let suffix = detail.isEmpty ? "" : " (\(detail))"
        if condition {
            log("PASS  \(label)\(suffix)")
        } else {
            log("FAIL  \(label)\(suffix)")
            failures.append(label)
        }
    }

    func warn(_ label: String) {
        log("WARN  \(label)")
        warnings.append(label)
    }
}

struct CheckError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

let checker = Checker()

// MARK: Test data

let oldIdentifier = "6F1D2E9C-0A4B-4C1E-9E59-3C7A1B2D4E5F"
let exifDate = "2023:08:14 18:42:07"
let exifOffset = "+02:00"
let latitude = 48.858370
let longitude = 2.294481
let altitude = 35.0
let orientation = 6
let make = "Apple"
let model = "iPhone 15 Pro"
let movieDate = "2023-08-14T18:42:07+0200"
let movieLocation = "+48.8584+002.2945+035.000/"
let stillSeconds = 1.5
let videoWidth = 1440
let videoHeight = 1080
let frameCount = 90

// MARK: Writing an iPhone-like still

func makeImage(width: Int, height: Int) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    var seed: UInt32 = 0x1234_5678
    for row in 0..<height {
        for col in 0..<width {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Int((seed >> 26) & 0x1F)
            let offset = row * bytesPerRow + col * 4
            pixels[offset] = UInt8((col * 255 / max(1, width - 1) + noise) & 0xFF)
            pixels[offset + 1] = UInt8((row * 255 / max(1, height - 1) + noise) & 0xFF)
            pixels[offset + 2] = UInt8(((col + row) / 8 + noise) & 0xFF)
            pixels[offset + 3] = 0xFF
        }
    }
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let provider = CGDataProvider(data: Data(pixels) as CFData),
          let image = CGImage(
              width: width,
              height: height,
              bitsPerComponent: 8,
              bitsPerPixel: 32,
              bytesPerRow: bytesPerRow,
              space: space,
              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
              provider: provider,
              decode: nil,
              shouldInterpolate: false,
              intent: .defaultIntent
          )
    else { throw CheckError("couldn't make a test image") }
    return image
}

func iPhoneLikeProperties() -> [CFString: Any] {
    [
        kCGImagePropertyOrientation: orientation,
        kCGImageDestinationLossyCompressionQuality: 1.0,
        kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFMake: make,
            kCGImagePropertyTIFFModel: model,
            kCGImagePropertyTIFFOrientation: orientation,
        ] as [CFString: Any],
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: exifDate,
            kCGImagePropertyExifDateTimeDigitized: exifDate,
            kCGImagePropertyExifOffsetTimeOriginal: exifOffset,
        ] as [CFString: Any],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: latitude,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: longitude,
            kCGImagePropertyGPSLongitudeRef: "E",
            kCGImagePropertyGPSAltitude: altitude,
            kCGImagePropertyGPSAltitudeRef: 0,
        ] as [CFString: Any],
        kCGImagePropertyMakerAppleDictionary: [
            LivePhotoBuilder.makerAppleContentIdentifierKey: oldIdentifier,
        ] as [String: Any],
    ]
}

func writeSourceStill(to url: URL, format: LivePhotoBuilder.StillFormat) throws {
    let image = try makeImage(width: 3024, height: 2268)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.typeIdentifier, 1, nil) else {
        throw CheckError("no \(format.rawValue) encoder")
    }
    CGImageDestinationAddImage(destination, image, iPhoneLikeProperties() as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CheckError("couldn't write the \(format.rawValue) source") }
}

struct StillReport {
    var type = "?"
    var identifier: String?
    var dateTimeOriginal: String?
    var offsetTimeOriginal: String?
    var latitude: Double?
    var latitudeRef: String?
    var longitude: Double?
    var longitudeRef: String?
    var orientation: Int?
    var make: String?
    var model: String?
    var width = 0
    var height = 0
}

func readStill(_ url: URL) -> StillReport {
    var report = StillReport()
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return report }
    report.type = (CGImageSourceGetType(source) as String?) ?? "?"
    let index = CGImageSourceGetPrimaryImageIndex(source)
    let properties = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]) ?? [:]
    report.identifier = LivePhotoBuilder.stillContentIdentifier(at: url)
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
    report.dateTimeOriginal = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
    report.offsetTimeOriginal = exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String
    let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any]
    report.latitude = (gps?[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue
    report.latitudeRef = gps?[kCGImagePropertyGPSLatitudeRef] as? String
    report.longitude = (gps?[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue
    report.longitudeRef = gps?[kCGImagePropertyGPSLongitudeRef] as? String
    report.orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue
    let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
    report.make = tiff?[kCGImagePropertyTIFFMake] as? String
    report.model = tiff?[kCGImagePropertyTIFFModel] as? String
    report.width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
    report.height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
    return report
}

func describe(_ report: StillReport, _ title: String, bytes: Int64) {
    checker.log("      \(title): \(report.type), \(report.width)x\(report.height), \(bytes) bytes, orientation \(report.orientation.map(String.init) ?? "none")")
    checker.log("        {MakerApple}[17] = \(report.identifier ?? "none")")
    checker.log("        DateTimeOriginal = \(report.dateTimeOriginal ?? "none") \(report.offsetTimeOriginal ?? "")")
    checker.log("        GPS = \(report.latitude.map { String(format: "%.6f", $0) } ?? "none") \(report.latitudeRef ?? ""), \(report.longitude.map { String(format: "%.6f", $0) } ?? "none") \(report.longitudeRef ?? "")")
    checker.log("        Make/Model = \(report.make ?? "none") / \(report.model ?? "none")")
}

// MARK: Writing an iPhone-like motion movie

func mdta(_ key: String) -> AVMetadataIdentifier {
    AVMetadataIdentifier(rawValue: "mdta/" + key)
}

func textItem(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
    let item = AVMutableMetadataItem()
    item.identifier = identifier
    item.value = value as NSString
    item.dataType = kCMMetadataBaseDataType_UTF8 as String
    return item
}

func fillNoise(_ buffer: CVPixelBuffer, frame: Int) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    var seed = UInt32(truncatingIfNeeded: frame &* 2_654_435_761 &+ 1)
    for row in 0..<height {
        let pixels = base.advanced(by: row * rowBytes).assumingMemoryBound(to: UInt32.self)
        for col in 0..<width {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (seed >> 25) & 0x3F
            let red = UInt32((col + frame * 8) & 0xFF) ^ noise
            let green = (UInt32(row & 0xFF) &+ noise) & 0xFF
            pixels[col] = 0xFF00_0000 | (red << 16) | (green << 8) | noise
        }
    }
}

func audioFormat() throws -> CMAudioFormatDescription {
    var description = AudioStreamBasicDescription(
        mSampleRate: 44_100,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
        mBytesPerPacket: 2,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    var format: CMAudioFormatDescription?
    let status = CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault,
        asbd: &description,
        layoutSize: 0,
        layout: nil,
        magicCookieSize: 0,
        magicCookie: nil,
        extensions: nil,
        formatDescriptionOut: &format
    )
    guard status == noErr, let format else { throw CheckError("no audio format (\(status))") }
    return format
}

func audioBuffer(firstSample: Int, count: Int, format: CMAudioFormatDescription) throws -> CMSampleBuffer {
    var samples = [Int16](repeating: 0, count: count)
    for index in 0..<count {
        let time = Double(firstSample + index) / 44_100
        samples[index] = Int16(sin(2 * Double.pi * 440 * time) * 6000)
    }
    let length = count * MemoryLayout<Int16>.size
    var block: CMBlockBuffer?
    var status = CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault,
        memoryBlock: nil,
        blockLength: length,
        blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil,
        offsetToData: 0,
        dataLength: length,
        flags: 0,
        blockBufferOut: &block
    )
    guard status == noErr, let block else { throw CheckError("no audio block (\(status))") }
    status = samples.withUnsafeBytes { raw -> OSStatus in
        guard let base = raw.baseAddress else { return -1 }
        return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
    }
    guard status == noErr else { throw CheckError("couldn't fill audio (\(status))") }
    var buffer: CMSampleBuffer?
    status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: kCFAllocatorDefault,
        dataBuffer: block,
        formatDescription: format,
        sampleCount: count,
        presentationTimeStamp: CMTime(value: CMTimeValue(firstSample), timescale: 44_100),
        packetDescriptions: nil,
        sampleBufferOut: &buffer
    )
    guard status == noErr, let buffer else { throw CheckError("no audio sample buffer (\(status))") }
    return buffer
}

func writeSourceMovie(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    writer.metadata = [
        textItem(.quickTimeMetadataCreationDate, movieDate),
        textItem(.quickTimeMetadataLocationISO6709, movieLocation),
        textItem(.quickTimeMetadataMake, make),
        textItem(.quickTimeMetadataModel, model),
        LivePhotoBuilder.contentIdentifierItem(oldIdentifier),
    ]
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: videoWidth,
        AVVideoHeightKey: videoHeight,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 25_000_000],
    ])
    video.expectsMediaDataInRealTime = false
    video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(videoHeight), ty: 0)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: video,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: videoWidth,
            kCVPixelBufferHeightKey as String: videoHeight,
        ]
    )
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 1,
        AVSampleRateKey: 44_100,
        AVEncoderBitRateKey: 64_000,
    ])
    audio.expectsMediaDataInRealTime = false
    let (marker, markerAdaptor) = try LivePhotoBuilder.stillImageTimeInput()
    for input in [video, audio, marker] {
        guard writer.canAdd(input) else { throw CheckError("writer can't add a \(input.mediaType.rawValue) input") }
        writer.add(input)
    }
    guard writer.startWriting() else { throw CheckError("startWriting failed: \(writer.error.map { "\($0)" } ?? "unknown")") }
    writer.startSession(atSourceTime: .zero)
    let group = AVTimedMetadataGroup(
        items: [LivePhotoBuilder.stillImageTimeItem()],
        timeRange: CMTimeRange(start: CMTime(seconds: stillSeconds, preferredTimescale: 600), duration: CMTime(value: 1, timescale: 100))
    )
    guard markerAdaptor.append(group) else { throw CheckError("couldn't write the source marker") }
    marker.markAsFinished()

    // Feeds whichever input is ready, so the writer's interleaving can't wait on a track that isn't being fed.
    let format = try audioFormat()
    let samplesPerChunk = 1024
    let totalSamples = 44_100 * frameCount / 30
    var frame = 0
    var sample = 0
    var idle = 0
    while frame < frameCount || sample < totalSamples {
        var progressed = false
        if frame < frameCount, video.isReadyForMoreMediaData {
            guard let pool = adaptor.pixelBufferPool else { throw CheckError("no pixel buffer pool") }
            var created: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
            guard let buffer = created else { throw CheckError("couldn't create a pixel buffer") }
            fillNoise(buffer, frame: frame)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)) else {
                throw CheckError("video append failed: \(writer.error.map { "\($0)" } ?? "unknown")")
            }
            frame += 1
            if frame == frameCount { video.markAsFinished() }
            progressed = true
        }
        if sample < totalSamples, audio.isReadyForMoreMediaData {
            let count = min(samplesPerChunk, totalSamples - sample)
            let samples = try audioBuffer(firstSample: sample, count: count, format: format)
            guard audio.append(samples) else {
                throw CheckError("audio append failed: \(writer.error.map { "\($0)" } ?? "unknown")")
            }
            sample += count
            if sample >= totalSamples { audio.markAsFinished() }
            progressed = true
        }
        if progressed {
            idle = 0
        } else {
            idle += 1
            if idle > 4000 { throw CheckError("the source writer stopped accepting media (frame \(frame), sample \(sample))") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        writer.finishWriting { continuation.resume() }
    }
    guard writer.status == .completed else {
        throw CheckError("writing the source failed: \(writer.error.map { "\($0)" } ?? "status \(writer.status.rawValue)")")
    }
}

struct MovieReport {
    var identifier: String?
    var marker: LivePhotoBuilder.StillImageTimeMarker?
    var metadataTracks = 0
    var codec = "?"
    var audioTracks = 0
    var duration = 0.0
    var displaySize = CGSize.zero
    var creationDate: Date?
    var location: CLLocation?
}

func fourCC(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
}

func readMovie(_ url: URL) async throws -> MovieReport {
    let asset = AVURLAsset(url: url)
    var report = MovieReport()
    report.identifier = await LivePhotoBuilder.videoContentIdentifier(of: asset)
    report.marker = await LivePhotoBuilder.stillImageTimeMarker(in: asset)
    report.metadataTracks = try await asset.loadTracks(withMediaType: .metadata).count
    report.audioTracks = try await asset.loadTracks(withMediaType: .audio).count
    report.duration = try await asset.load(.duration).seconds
    if let track = try await asset.loadTracks(withMediaType: .video).first {
        let (size, transform, descriptions) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        report.displaySize = CGSize(width: abs(rect.width), height: abs(rect.height))
        if let description = descriptions.first {
            report.codec = fourCC(CMFormatDescriptionGetMediaSubType(description))
        }
    }
    let entries = await ShrinkMetadata.entries(of: asset)
    for entry in entries {
        if ShrinkMetadata.isDate(entry), report.creationDate == nil {
            report.creationDate = ShrinkMetadata.date(from: entry.value)
        }
        if ShrinkMetadata.isLocation(entry), report.location == nil {
            report.location = ShrinkMetadata.string(from: entry.value).flatMap(ShrinkMetadata.parseISO6709)
        }
    }
    return report
}

func describe(_ report: MovieReport, _ title: String, bytes: Int64) {
    checker.log("      \(title): codec \(report.codec), displays \(Int(report.displaySize.width))x\(Int(report.displaySize.height)), \(String(format: "%.2f", report.duration)) s, \(bytes) bytes, \(report.audioTracks) audio and \(report.metadataTracks) metadata track(s)")
    checker.log("        com.apple.quicktime.content.identifier = \(report.identifier ?? "none")")
    if let marker = report.marker {
        checker.log("        com.apple.quicktime.still-image-time = \(marker.value.map(String.init) ?? "?") at \(String(format: "%.3f", marker.time.seconds)) s")
    } else {
        checker.log("        com.apple.quicktime.still-image-time = none")
    }
    checker.log("        creation date = \(report.creationDate.map { ShrinkMetadata.iso8601($0, timeZone: TimeZone(secondsFromGMT: 0) ?? .current) } ?? "none"), location = \(report.location.map(ShrinkMetadata.iso6709) ?? "none")")
}

func close(_ a: Double?, _ b: Double, _ tolerance: Double = 0.000_01) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tolerance
}

// MARK: Run

@main
enum LivePhotoCheck {
    static func main() async {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("live-photo-check-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            print("FAIL  couldn't create a work directory: \(error)")
            exit(1)
        }

        checker.log("== Live Photo pairing round-trip ==")
        checker.log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        let canHEIC = writable.contains(UTType.heic.identifier)
        checker.log("HEIC encoder available: \(canHEIC)")

        do {
            // Source still, as the camera writes it (HEIC when the runner can encode it).
            let sourceFormat: LivePhotoBuilder.StillFormat = canHEIC ? .heic : .jpeg
            let sourceStill = work.appendingPathComponent("IMG_0001").appendingPathExtension(sourceFormat.fileExtension)
            try writeSourceStill(to: sourceStill, format: sourceFormat)
            let sourceStillReport = readStill(sourceStill)
            let sourceStillBytes = LivePhotoBuilder.fileSize(at: sourceStill)
            checker.log("")
            checker.log("-- Source still")
            describe(sourceStillReport, "source", bytes: sourceStillBytes)
            checker.log("INFO  ImageIO wrote the source maker note: \(sourceStillReport.identifier == oldIdentifier)")

            // Source movie, as the camera writes it.
            let sourceMovie = work.appendingPathComponent("IMG_0001.mov")
            try await writeSourceMovie(to: sourceMovie)
            let sourceMovieReport = try await readMovie(sourceMovie)
            let sourceMovieBytes = LivePhotoBuilder.fileSize(at: sourceMovie)
            checker.log("")
            checker.log("-- Source movie")
            describe(sourceMovieReport, "source", bytes: sourceMovieBytes)
            checker.check(sourceMovieReport.identifier == oldIdentifier, "source movie has the old content identifier")
            checker.check(sourceMovieReport.marker != nil, "source movie has a still-image-time track")

            // Rebuild exactly as LivePhotoShrinkPipeline does.
            let newIdentifier = LivePhotoBuilder.newContentIdentifier()
            let base = "Picnic-Live-\(UUID().uuidString)"
            let still = try LivePhotoBuilder.writeStill(from: sourceStill, to: work, baseName: base, contentIdentifier: newIdentifier)
            let sourceAsset = AVURLAsset(url: sourceMovie)
            let stillTime = await LivePhotoBuilder.stillImageTime(in: sourceAsset)
            checker.check(close(stillTime?.seconds, stillSeconds, 0.02), "still-image-time read from the source", stillTime.map { String(format: "%.3f s", $0.seconds) } ?? "none")
            let entries = await ShrinkMetadata.entries(of: sourceAsset)
            let metadata = ShrinkMetadata.exportItems(from: entries, library: nil)
            let movieURL = work.appendingPathComponent(base).appendingPathExtension("mov")
            let movie = try await LivePhotoBuilder.writeVideo(
                from: sourceAsset,
                to: movieURL,
                contentIdentifier: newIdentifier,
                stillTime: stillTime,
                metadata: metadata
            )

            let stillReport = readStill(still.url)
            let movieReport = try await readMovie(movie.url)
            checker.log("")
            checker.log("-- Rebuilt pair (content identifier \(newIdentifier))")
            describe(stillReport, "still", bytes: still.bytes)
            describe(movieReport, "movie", bytes: movie.bytes)
            checker.log("      movie bitrate target \(movie.bitrate) bit/s, codec \(movie.codec)")

            checker.check(stillReport.identifier == newIdentifier, "still: {MakerApple}[17] is the new identifier", stillReport.identifier ?? "none")
            checker.check(movieReport.identifier == newIdentifier, "movie: com.apple.quicktime.content.identifier is the new identifier", movieReport.identifier ?? "none")
            checker.check(stillReport.identifier != nil && stillReport.identifier == movieReport.identifier, "pair: still and movie share one content identifier")
            checker.check(movieReport.marker != nil, "movie: still-image-time metadata track present", "\(movieReport.metadataTracks) metadata track(s)")
            checker.check(movieReport.marker?.value == -1, "movie: still-image-time value is -1", movieReport.marker?.value.map(String.init) ?? "none")
            checker.check(close(movieReport.marker?.time.seconds, stillSeconds, 0.02), "movie: still-image-time at the still's moment", movieReport.marker.map { String(format: "%.3f s", $0.time.seconds) } ?? "none")
            checker.check(stillReport.type == UTType.heic.identifier || !canHEIC, "still: written as HEIC", stillReport.type)
            if still.format != .heic && canHEIC {
                checker.warn("still fell back to JPEG: this ImageIO didn't keep the maker note in HEIC")
            }
            checker.check(stillReport.dateTimeOriginal == exifDate, "still: EXIF DateTimeOriginal kept", stillReport.dateTimeOriginal ?? "none")
            checker.check(stillReport.offsetTimeOriginal == exifOffset, "still: EXIF OffsetTimeOriginal kept", stillReport.offsetTimeOriginal ?? "none")
            checker.check(close(stillReport.latitude, latitude) && stillReport.latitudeRef == "N", "still: GPS latitude kept", "\(stillReport.latitude.map { String($0) } ?? "none") \(stillReport.latitudeRef ?? "")")
            checker.check(close(stillReport.longitude, longitude) && stillReport.longitudeRef == "E", "still: GPS longitude kept", "\(stillReport.longitude.map { String($0) } ?? "none") \(stillReport.longitudeRef ?? "")")
            checker.check(stillReport.orientation == orientation, "still: orientation kept", stillReport.orientation.map(String.init) ?? "none")
            checker.check(stillReport.make == make && stillReport.model == model, "still: make and model kept")
            checker.check(stillReport.width == sourceStillReport.width && stillReport.height == sourceStillReport.height, "still: full resolution kept", "\(stillReport.width)x\(stillReport.height)")
            checker.check(still.bytes < sourceStillBytes, "still: smaller than the source", "\(sourceStillBytes) -> \(still.bytes) bytes")
            checker.check(movieReport.codec == "hvc1" || movieReport.codec == "hev1", "movie: re-encoded to HEVC", movieReport.codec)
            checker.check(movieReport.audioTracks == 1, "movie: audio kept")
            checker.check(abs(movieReport.duration - sourceMovieReport.duration) < 0.1, "movie: full length kept", String(format: "%.2f s", movieReport.duration))
            checker.check(movieReport.displaySize == sourceMovieReport.displaySize, "movie: orientation and size kept", "\(Int(movieReport.displaySize.width))x\(Int(movieReport.displaySize.height))")
            checker.check(movie.bytes < sourceMovieBytes, "movie: smaller than the source", "\(sourceMovieBytes) -> \(movie.bytes) bytes")
            checker.check(movieReport.creationDate != nil && movieReport.creationDate == sourceMovieReport.creationDate, "movie: creation date kept")
            var locationDistance = Double.infinity
            if let kept = movieReport.location, let original = sourceMovieReport.location {
                locationDistance = kept.distance(from: original)
            }
            checker.check(locationDistance < 1, "movie: location kept", movieReport.location.map(ShrinkMetadata.iso6709) ?? "none")

            // The fallback path the app takes if HEIC ever stops keeping the maker note.
            let jpeg = try LivePhotoBuilder.writeStill(from: sourceStill, to: work, baseName: base + "-jpeg", contentIdentifier: newIdentifier, formats: [.jpeg])
            checker.check(LivePhotoBuilder.stillContentIdentifier(at: jpeg.url) == newIdentifier, "JPEG fallback: {MakerApple}[17] is the new identifier")
        } catch {
            checker.check(false, "round-trip ran", "\(error)")
        }

        try? FileManager.default.removeItem(at: work)

        checker.log("")
        checker.log(checker.failures.isEmpty
            ? "RESULT: the rebuilt still and movie pair as a Live Photo and keep date, place and orientation (\(checker.warnings.count) warning(s))"
            : "RESULT: \(checker.failures.count) check(s) failed: \(checker.failures.joined(separator: "; "))")

        if let summaryPath = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"],
           let handle = FileHandle(forWritingAtPath: summaryPath) {
            handle.seekToEndOfFile()
            let body = "## Live Photo pairing round-trip\n\n```\n" + checker.lines.joined(separator: "\n") + "\n```\n"
            handle.write(Data(body.utf8))
            handle.closeFile()
        }

        exit(checker.failures.isEmpty ? 0 : 1)
    }
}
