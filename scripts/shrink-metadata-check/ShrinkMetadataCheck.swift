// Proves that a shrunk copy keeps its date and location inside the file.
//
// Compiled in CI together with the app's own Picnic/Features/VideoShrink/ShrinkMetadata.swift:
//
//   swiftc -parse-as-library -o shrink-metadata-check \
//     Picnic/Features/VideoShrink/ShrinkMetadata.swift scripts/shrink-metadata-check/ShrinkMetadataCheck.swift
//
// It writes short test videos with AVAssetWriter, exports them the way Video Shrink does (AVAssetExportSession,
// AVAssetExportPresetHEVC1920x1080, .mov, session.metadata from ShrinkMetadata), reads the results back and
// exits non-zero if the date, location or orientation didn't survive.

import AVFoundation
import CoreLocation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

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

let embeddedDateString = "2019-07-14T09:26:53+0200"
let embeddedLocationString = "+48.8584+002.2945+035.000/"
let embeddedAccuracy = "4.766546"
let embeddedMake = "Apple"
let embeddedModel = "iPhone 15 Pro"
let embeddedSoftware = "17.4.1"
/// Portrait recording: the pixels are landscape and the track is rotated 90°.
let portrait = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 720, ty: 0)

func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
    let item = AVMutableMetadataItem()
    item.identifier = identifier
    item.value = value as NSString
    item.dataType = kCMMetadataBaseDataType_UTF8 as String
    return item
}

func mdta(_ key: String) -> AVMetadataIdentifier {
    AVMetadataIdentifier(rawValue: "mdta/" + key)
}

func iPhoneLikeMetadata() -> [AVMetadataItem] {
    [
        item(.quickTimeMetadataCreationDate, embeddedDateString),
        item(.quickTimeMetadataLocationISO6709, embeddedLocationString),
        item(ShrinkMetadata.locationAccuracyIdentifier, embeddedAccuracy),
        item(.quickTimeMetadataMake, embeddedMake),
        item(.quickTimeMetadataModel, embeddedModel),
        item(.quickTimeMetadataSoftware, embeddedSoftware),
        item(mdta("com.apple.quicktime.content.identifier"), "6F1D2E9C-0A4B-4C1E-9E59-3C7A1B2D4E5F"),
    ]
}

// MARK: Writing a test video

enum SourceKind {
    case sdr
    case hlg
}

func writeVideo(to url: URL, metadata: [AVMetadataItem], transform: CGAffineTransform, kind: SourceKind) async throws {
    let width = 1280
    let height = 720
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    writer.metadata = metadata

    var settings: [String: Any] = [
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
    ]
    let pixelFormat: OSType
    switch kind {
    case .sdr:
        settings[AVVideoCodecKey] = AVVideoCodecType.h264
        settings[AVVideoColorPropertiesKey] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ]
        pixelFormat = kCVPixelFormatType_32BGRA
    case .hlg:
        settings[AVVideoCodecKey] = AVVideoCodecType.hevc
        settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
        settings[AVVideoColorPropertiesKey] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
        ]
        pixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    }

    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    input.transform = transform
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
    )
    guard writer.canAdd(input) else { throw CheckError("writer can't add the video input") }
    writer.add(input)
    guard writer.startWriting() else {
        throw CheckError("startWriting failed: \(writer.error.map { "\($0)" } ?? "unknown")")
    }
    writer.startSession(atSourceTime: .zero)

    for frame in 0..<60 {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        guard let pool = adaptor.pixelBufferPool else { throw CheckError("no pixel buffer pool") }
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
        guard let buffer = created else { throw CheckError("couldn't create a pixel buffer") }
        fill(buffer, frame: frame)
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)) else {
            throw CheckError("append failed: \(writer.error.map { "\($0)" } ?? "unknown")")
        }
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
        throw CheckError("writing failed: \(writer.error.map { "\($0)" } ?? "status \(writer.status.rawValue)")")
    }
}

/// A moving gradient, so the encoder has something to do.
func fill(_ buffer: CVPixelBuffer, frame: Int) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let planes = max(1, CVPixelBufferGetPlaneCount(buffer))
    for plane in 0..<planes {
        let isPlanar = CVPixelBufferIsPlanar(buffer)
        let base = isPlanar ? CVPixelBufferGetBaseAddressOfPlane(buffer, plane) : CVPixelBufferGetBaseAddress(buffer)
        guard let base else { continue }
        let rowBytes = isPlanar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) : CVPixelBufferGetBytesPerRow(buffer)
        let rows = isPlanar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        for row in 0..<rows {
            let value = Int32(plane == 0 ? (row + frame * 4) & 0xFF : 0x80)
            memset(base.advanced(by: row * rowBytes), value, rowBytes)
        }
    }
}

// MARK: Exporting like Video Shrink

func export(_ source: URL, to output: URL, preset: String, metadata: [AVMetadataItem]?) async throws {
    let asset = AVURLAsset(url: source)
    guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
        throw CheckError("no export session for \(preset)")
    }
    session.outputURL = output
    session.outputFileType = .mov
    session.shouldOptimizeForNetworkUse = true
    if let metadata {
        session.metadata = metadata
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        session.exportAsynchronously {
            continuation.resume()
        }
    }
    guard session.status == .completed else {
        throw CheckError("export failed: \(session.error.map { "\($0)" } ?? "status \(session.status.rawValue)")")
    }
}

/// The app's path: `VideoShrinkService.exportMetadata` loads the source's entries and builds the items with the
/// PHAsset's date and location as `library`.
func appMetadata(for source: URL, library: ShrinkMetadata.Library?) async -> [AVMetadataItem] {
    let entries = await ShrinkMetadata.entries(of: AVURLAsset(url: source))
    return ShrinkMetadata.exportItems(from: entries, library: library)
}

// MARK: Reading back

struct FileReport {
    var identifiers: [String] = []
    var values: [String: String] = [:]
    var creationDate: Date?
    var location: CLLocation?
    var transform: CGAffineTransform = .identity
    var naturalSize: CGSize = .zero
    var codec = "?"
    var transfer = "?"
    var primaries = "?"

    var displaySize: CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    func value(_ identifier: AVMetadataIdentifier) -> String? {
        values[identifier.rawValue]
    }
}

func fourCC(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
}

func read(_ url: URL) async throws -> FileReport {
    let asset = AVURLAsset(url: url)
    var report = FileReport()
    for item in try await asset.load(.metadata) {
        guard let identifier = item.identifier else { continue }
        report.identifiers.append(identifier.rawValue)
        if let string = try? await item.load(.stringValue) {
            report.values[identifier.rawValue] = string
        } else if let date = try? await item.load(.dateValue) {
            report.values[identifier.rawValue] = ShrinkMetadata.iso8601(date, timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
        }
    }
    let dateText = report.value(.quickTimeMetadataCreationDate) ?? report.value(.quickTimeUserDataCreationDate)
    report.creationDate = dateText.flatMap(ShrinkMetadata.parseDate)
    let locationText = report.value(.quickTimeMetadataLocationISO6709) ?? report.value(.quickTimeUserDataLocationISO6709)
    report.location = locationText.flatMap(ShrinkMetadata.parseISO6709)

    if let track = try await asset.loadTracks(withMediaType: .video).first {
        let (transform, size, descriptions) = try await track.load(.preferredTransform, .naturalSize, .formatDescriptions)
        report.transform = transform
        report.naturalSize = size
        if let description = descriptions.first {
            report.codec = fourCC(CMFormatDescriptionGetMediaSubType(description))
            if let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String {
                report.transfer = transfer
            }
            if let primaries = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String {
                report.primaries = primaries
            }
        }
    }
    return report
}

func describe(_ report: FileReport, _ title: String) {
    checker.log("      \(title): codec \(report.codec), \(Int(report.naturalSize.width))x\(Int(report.naturalSize.height)), displays \(Int(report.displaySize.width))x\(Int(report.displaySize.height)), transfer \(report.transfer), primaries \(report.primaries)")
    for identifier in report.identifiers {
        checker.log("        \(identifier) = \(report.values[identifier] ?? "<non-text>")")
    }
    if report.identifiers.isEmpty {
        checker.log("        (no metadata)")
    }
}

func sameMoment(_ a: Date?, _ b: Date?) -> Bool {
    guard let a, let b else { return false }
    return abs(a.timeIntervalSince(b)) < 1
}

func samePlace(_ a: CLLocation?, _ b: CLLocation?) -> Bool {
    guard let a, let b else { return false }
    return abs(a.coordinate.latitude - b.coordinate.latitude) < 0.000_15
        && abs(a.coordinate.longitude - b.coordinate.longitude) < 0.000_15
        && abs(a.altitude - b.altitude) < 0.5
}

func text(_ date: Date?) -> String {
    date.map { ShrinkMetadata.iso8601($0, timeZone: TimeZone(secondsFromGMT: 0) ?? .current) } ?? "none"
}

func text(_ location: CLLocation?) -> String {
    location.map(ShrinkMetadata.iso6709) ?? "none"
}

// MARK: Run

@main
enum ShrinkMetadataCheck {
    static func main() async {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("shrink-metadata-check-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            print("FAIL  couldn't create a work directory: \(error)")
            exit(1)
        }

        checker.log("== Shrink metadata round-trip ==")
        checker.log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

        // Pure formatting and parsing.
        let parsedApple = ShrinkMetadata.parseDate(embeddedDateString)
        checker.check(text(parsedApple) == "2019-07-14T07:26:53Z", "parse Apple-style creation date", "\(embeddedDateString) -> \(text(parsedApple))")
        let synthesizedLocation = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 37.3318, longitude: -122.0312),
            altitude: 10,
            horizontalAccuracy: 5,
            verticalAccuracy: 3,
            course: 90,
            speed: 1.5,
            timestamp: Date(timeIntervalSince1970: 1_614_967_200)
        )
        checker.check(ShrinkMetadata.iso6709(synthesizedLocation) == "+37.3318-122.0312+010.000/", "format ISO 6709", ShrinkMetadata.iso6709(synthesizedLocation))
        checker.check(samePlace(ShrinkMetadata.parseISO6709("+4043.1-07359.9+010/"), CLLocation(coordinate: CLLocationCoordinate2D(latitude: 40.718333, longitude: -73.998333), altitude: 10, horizontalAccuracy: 0, verticalAccuracy: 0, timestamp: Date())), "parse ISO 6709 degrees-minutes")

        let presets = AVAssetExportSession.allExportPresets()
        let preset = AVAssetExportPresetHEVC1920x1080
        checker.log("HEVC 1920x1080 preset available: \(presets.contains(preset))")

        do {
            // Source A: an iPhone-like recording with its own metadata, portrait.
            let sourceA = work.appendingPathComponent("source-a.mov")
            try await writeVideo(to: sourceA, metadata: iPhoneLikeMetadata(), transform: portrait, kind: .sdr)
            let sourceReport = try await read(sourceA)
            checker.log("")
            checker.log("-- Source A (embedded date and location, portrait)")
            describe(sourceReport, "source")
            checker.check(sameMoment(sourceReport.creationDate, parsedApple), "source A has the embedded date", text(sourceReport.creationDate))
            checker.check(sourceReport.location != nil, "source A has the embedded location", text(sourceReport.location))

            // Baseline: what the exporter keeps on its own (session.metadata left nil, as before this fix).
            let baseline = work.appendingPathComponent("baseline.mov")
            try await export(sourceA, to: baseline, preset: preset, metadata: nil)
            let baselineReport = try await read(baseline)
            checker.log("")
            checker.log("-- Baseline: export with session.metadata = nil (the old behaviour)")
            describe(baselineReport, "output")
            checker.log("      baseline date: \(text(baselineReport.creationDate)), location: \(text(baselineReport.location)) (informational)")

            // Case A: the app's path, Photos agreeing with the file.
            let libraryA = ShrinkMetadata.Library(creationDate: parsedApple, location: ShrinkMetadata.parseISO6709(embeddedLocationString))
            let metadataA = await appMetadata(for: sourceA, library: libraryA)
            let outputA = work.appendingPathComponent("output-a.mov")
            try await export(sourceA, to: outputA, preset: preset, metadata: metadataA)
            let reportA = try await read(outputA)
            checker.log("")
            checker.log("-- Case A: embedded metadata, exported with ShrinkMetadata (\(metadataA.count) items)")
            describe(reportA, "output")
            checker.check(sameMoment(reportA.creationDate, sourceReport.creationDate), "A: creation date kept", "\(text(sourceReport.creationDate)) -> \(text(reportA.creationDate))")
            checker.check(samePlace(reportA.location, sourceReport.location), "A: location kept", "\(text(sourceReport.location)) -> \(text(reportA.location))")
            checker.check(reportA.value(.quickTimeMetadataLocationISO6709) == embeddedLocationString, "A: ISO 6709 string unchanged", reportA.value(.quickTimeMetadataLocationISO6709) ?? "none")
            checker.check(reportA.value(ShrinkMetadata.locationAccuracyIdentifier) == embeddedAccuracy, "A: horizontal accuracy kept", reportA.value(ShrinkMetadata.locationAccuracyIdentifier) ?? "none")
            checker.check(reportA.value(.quickTimeMetadataMake) == embeddedMake, "A: make kept", reportA.value(.quickTimeMetadataMake) ?? "none")
            checker.check(reportA.value(.quickTimeMetadataModel) == embeddedModel, "A: model kept", reportA.value(.quickTimeMetadataModel) ?? "none")
            checker.check(reportA.value(.quickTimeMetadataSoftware) == embeddedSoftware, "A: software kept", reportA.value(.quickTimeMetadataSoftware) ?? "none")
            checker.check(
                reportA.displaySize.height > reportA.displaySize.width,
                "A: portrait orientation kept",
                "transform \(reportA.transform), displays \(Int(reportA.displaySize.width))x\(Int(reportA.displaySize.height))"
            )
            if reportA.value(mdta("com.apple.quicktime.content.identifier")) != nil {
                checker.warn("A: the Live Photo content identifier was carried over although ShrinkMetadata dropped it")
            } else {
                checker.log("PASS  A: stale content identifier dropped")
            }

            // Case B: a file with no metadata of its own (like a slow-motion composition), Photos knows date and place.
            let sourceB = work.appendingPathComponent("source-b.mov")
            try await writeVideo(to: sourceB, metadata: [], transform: .identity, kind: .sdr)
            let libraryDate = Date(timeIntervalSince1970: 1_614_967_200)
            let libraryB = ShrinkMetadata.Library(creationDate: libraryDate, location: synthesizedLocation)
            let metadataB = await appMetadata(for: sourceB, library: libraryB)
            let outputB = work.appendingPathComponent("output-b.mov")
            try await export(sourceB, to: outputB, preset: preset, metadata: metadataB)
            let reportB = try await read(outputB)
            checker.log("")
            checker.log("-- Case B: no embedded metadata, date and location from Photos (\(metadataB.count) items)")
            describe(reportB, "output")
            checker.check(sameMoment(reportB.creationDate, libraryDate), "B: creation date written", "\(text(libraryDate)) -> \(text(reportB.creationDate))")
            checker.check(samePlace(reportB.location, synthesizedLocation), "B: location written", "\(text(synthesizedLocation)) -> \(text(reportB.location))")

            // Case C: the user removed the location in Photos, so the copy mustn't bring it back from the file.
            let libraryC = ShrinkMetadata.Library(creationDate: parsedApple, location: nil)
            let metadataC = await appMetadata(for: sourceA, library: libraryC)
            let outputC = work.appendingPathComponent("output-c.mov")
            try await export(sourceA, to: outputC, preset: preset, metadata: metadataC)
            let reportC = try await read(outputC)
            checker.log("")
            checker.log("-- Case C: location removed in Photos (\(metadataC.count) items)")
            describe(reportC, "output")
            checker.check(sameMoment(reportC.creationDate, parsedApple), "C: creation date kept", text(reportC.creationDate))
            checker.check(reportC.location == nil && reportC.value(ShrinkMetadata.locationAccuracyIdentifier) == nil, "C: no location in the file", text(reportC.location))

            // HDR: does the HEVC preset keep HLG? Informational, the runner may not encode 10-bit HEVC.
            checker.log("")
            checker.log("-- HDR (informational)")
            do {
                let sourceHDR = work.appendingPathComponent("source-hlg.mov")
                try await writeVideo(to: sourceHDR, metadata: iPhoneLikeMetadata(), transform: .identity, kind: .hlg)
                let sourceHDRReport = try await read(sourceHDR)
                let outputHDR = work.appendingPathComponent("output-hlg.mov")
                try await export(sourceHDR, to: outputHDR, preset: preset, metadata: await appMetadata(for: sourceHDR, library: libraryA))
                let reportHDR = try await read(outputHDR)
                describe(sourceHDRReport, "source")
                describe(reportHDR, "output")
                if reportHDR.transfer == sourceHDRReport.transfer && reportHDR.primaries == sourceHDRReport.primaries {
                    checker.log("PASS  HDR: transfer and primaries kept (\(reportHDR.transfer), \(reportHDR.primaries))")
                } else {
                    checker.warn("HDR: \(sourceHDRReport.transfer)/\(sourceHDRReport.primaries) became \(reportHDR.transfer)/\(reportHDR.primaries)")
                }
            } catch {
                checker.warn("HDR check skipped: \(error)")
            }
        } catch {
            checker.check(false, "round-trip ran", "\(error)")
        }

        try? FileManager.default.removeItem(at: work)

        checker.log("")
        checker.log(checker.failures.isEmpty
            ? "RESULT: file-level date and location survive the shrink export (\(checker.warnings.count) warning(s))"
            : "RESULT: \(checker.failures.count) check(s) failed: \(checker.failures.joined(separator: "; "))")

        if let summaryPath = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"],
           let handle = FileHandle(forWritingAtPath: summaryPath) {
            handle.seekToEndOfFile()
            let body = "## Shrink metadata round-trip\n\n```\n" + checker.lines.joined(separator: "\n") + "\n```\n"
            handle.write(Data(body.utf8))
            handle.closeFile()
        }

        exit(checker.failures.isEmpty ? 0 : 1)
    }
}
