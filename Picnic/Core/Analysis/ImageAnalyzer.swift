import Accelerate
import CoreGraphics
import CoreImage
import Foundation
import Photos
import UIKit
import Vision

/// A detected face: normalized Vision bounding box (origin bottom-left), capture quality and a crop feature print.
struct FaceAnalysis {
    var boundingBox: CGRect
    var quality: Double?
    var vector: [Float]?
}

/// Everything the engine learned about one asset. Written to `AssetRecord` by `AnalysisWriter`.
struct AssetAnalysis {
    let assetID: String
    var creationDate: Date?
    var mediaType: Int
    var subtypes: Int
    var latitude: Double?
    var longitude: Double?
    var isFavorite: Bool
    var byteSize: Int64 = 0

    /// True when the image pass ran (labels, blur, prints...). False for videos or images we could not load.
    var ranCore = false
    var blurScore: Double?
    var luminance: Double?
    var contrast: Double?
    var aestheticScore: Double?
    var isUtility: Bool?
    var labels: [String] = []
    var labelConfidences: [Double] = []
    var ocrText: String?
    var isDocument = false
    var featurePrint: [Float]?

    /// The image could not be loaded locally (iCloud only). Marked as analyzed so it is not retried every run.
    var unavailable = false
    var ranFaces = false
    var faces: [FaceAnalysis] = []

    init(asset: PHAsset) {
        assetID = asset.localIdentifier
        creationDate = asset.creationDate
        mediaType = asset.mediaType.rawValue
        subtypes = Int(asset.mediaSubtypes.rawValue)
        latitude = asset.location?.coordinate.latitude
        longitude = asset.location?.coordinate.longitude
        isFavorite = asset.isFavorite
    }
}

/// Runs the per-image Vision / Core Image / Accelerate work. Not thread-safe: use it from one actor.
final class ImageAnalyzer {
    /// Long side of the analysis thumbnail (px).
    static let thumbnailSide: CGFloat = 512
    /// Long side of the image used for face crops and document OCR (px).
    static let detailSide: CGFloat = 1_280

    private let imageManager = PHImageManager.default()
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    private static let documentLabels: Set<String> = [
        "document", "receipt", "text", "paper", "printed_page", "handwriting", "menu", "letter", "envelope",
        "book", "newspaper", "magazine", "poster", "whiteboard", "blackboard", "screenshot", "chart", "diagram"
    ]

    // MARK: Image loading

    /// Loads an up-oriented CGImage with the long side around `side` px. Local only (no iCloud download).
    func loadImage(_ asset: PHAsset, side: CGFloat) async -> CGImage? {
        if let image = await requestImage(asset, side: side, fast: false) { return image }
        // iCloud-optimized libraries may only keep a small local thumbnail.
        return await requestImage(asset, side: side, fast: true)
    }

    private func requestImage(_ asset: PHAsset, side: CGFloat, fast: Bool) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .fastFormat : .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        options.isSynchronous = false
        options.version = .current
        let target = CGSize(width: side, height: side)
        let manager = imageManager
        let once = ResumeOnce()
        let image: UIImage? = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            manager.requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                if degraded && image != nil { return }
                if once.claim() { continuation.resume(returning: image) }
            }
        }
        guard let image else { return nil }
        return Self.upright(image)
    }

    private static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.cgImage
    }

    // MARK: Core pass

    /// Labels, feature print, OCR, blur, luminance and (iOS 18) aesthetics. Optionally detects faces.
    /// Returns the face observations (in `image` coordinates) for the caller to crop.
    func analyzeCore(_ image: CGImage, into result: inout AssetAnalysis, detectFaces: Bool) -> [VNFaceObservation] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

        let classify = VNClassifyImageRequest()
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        featureRequest.imageCropAndScaleOption = .scaleFill
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false

        var requests: [VNRequest] = [classify, featureRequest, text]
        let faceRequest = VNDetectFaceRectanglesRequest()
        if detectFaces { requests.append(faceRequest) }

        var aesthetics: VNRequest?
        if #available(iOS 18.0, *) {
            let request = VNCalculateImageAestheticsScoresRequest()
            requests.append(request)
            aesthetics = request
        }

        // `perform` runs every request even if one fails, so read whatever succeeded.
        try? handler.perform(requests)

        let observations: [VNClassificationObservation] = classify.results ?? []
        let top = observations
            .filter { $0.confidence >= 0.15 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(12)
        result.labels = top.map { $0.identifier }
        result.labelConfidences = top.map { Double($0.confidence) }

        if let observation = featureRequest.results?.first {
            result.featurePrint = FeatureVector.make(from: observation)
        }

        let lines = Self.recognizedLines(text.results)
        if !lines.isEmpty { result.ocrText = lines.joined(separator: "\n") }
        result.isDocument = Self.looksLikeDocument(lines: lines, labels: result.labels, confidences: result.labelConfidences)

        if #available(iOS 18.0, *) {
            if let request = aesthetics as? VNCalculateImageAestheticsScoresRequest,
               let observation = request.results?.first {
                result.aestheticScore = Double(observation.overallScore)
                result.isUtility = observation.isUtility
            }
        }

        if let gray = Self.grayscale(image, maxSide: Int(Self.thumbnailSide)) {
            result.blurScore = Self.laplacianVariance(gray.pixels, width: gray.width, height: gray.height)
            result.contrast = Self.standardDeviation(gray.pixels)
        }
        result.luminance = averageLuminance(image)
        result.ranCore = true

        guard detectFaces else { return [] }
        let faces: [VNFaceObservation] = (faceRequest.results ?? [])
            .filter { $0.boundingBox.width >= 0.05 && $0.boundingBox.height >= 0.05 }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        return Array(faces.prefix(6))
    }

    /// Re-runs fast OCR on a sharper image (documents only) so search finds the words.
    func recognizeText(_ image: CGImage) -> String? {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        try? handler.perform([text])
        let lines = Self.recognizedLines(text.results)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: Faces

    /// Capture quality for each face plus a feature print of each face crop (from `detailImage`).
    func analyzeFaces(_ faces: [VNFaceObservation], thumbnail: CGImage, detailImage: CGImage?) -> [FaceAnalysis] {
        guard !faces.isEmpty else { return [] }
        let handler = VNImageRequestHandler(cgImage: thumbnail, orientation: .up, options: [:])
        let quality = VNDetectFaceCaptureQualityRequest()
        quality.inputFaceObservations = faces
        try? handler.perform([quality])
        let qualities: [VNFaceObservation] = quality.results ?? []

        let source = detailImage ?? thumbnail
        return faces.enumerated().map { index, face in
            var value: Float?
            if index < qualities.count {
                value = qualities[index].faceCaptureQuality
            }
            let vector = cropPrint(of: face.boundingBox, in: source)
            return FaceAnalysis(boundingBox: face.boundingBox, quality: value.map { Double($0) }, vector: vector)
        }
    }

    private func cropPrint(of box: CGRect, in image: CGImage) -> [Float]? {
        guard let crop = Self.crop(image, normalizedBox: box, padding: 0.25) else { return nil }
        let handler = VNImageRequestHandler(cgImage: crop, orientation: .up, options: [:])
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        try? handler.perform([request])
        guard let observation = request.results?.first else { return nil }
        return FeatureVector.make(from: observation)
    }

    /// Crops a Vision box (normalized, origin bottom-left) out of an up-oriented image, padded on every side.
    static func crop(_ image: CGImage, normalizedBox box: CGRect, padding: CGFloat) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        var rect = CGRect(
            x: box.minX * width,
            y: (1 - box.maxY) * height,
            width: box.width * width,
            height: box.height * height
        )
        rect = rect.insetBy(dx: -rect.width * padding, dy: -rect.height * padding)
        rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        guard rect.width >= 16, rect.height >= 16 else { return nil }
        return image.cropping(to: rect)
    }

    // MARK: Text helpers

    private static func recognizedLines(_ results: [VNRecognizedTextObservation]?) -> [String] {
        (results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.3 else { return nil }
            let line = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.isEmpty ? nil : line
        }
    }

    private static func looksLikeDocument(lines: [String], labels: [String], confidences: [Double]) -> Bool {
        let characters = lines.reduce(0) { $0 + $1.count }
        if lines.count >= 6 && characters >= 60 { return true }
        let documentish = zip(labels, confidences).contains { label, confidence in
            confidence >= 0.3 && documentLabels.contains(label)
        }
        return documentish && characters >= 15
    }

    // MARK: Pixel statistics

    /// 8-bit grayscale copy, scaled so the long side is at most `maxSide`.
    static func grayscale(_ image: CGImage, maxSide: Int) -> (pixels: [UInt8], width: Int, height: Int)? {
        let longSide = max(image.width, image.height)
        guard longSide > 0 else { return nil }
        let scale = min(1, Double(maxSide) / Double(longSide))
        let width = max(8, Int(Double(image.width) * scale))
        let height = max(8, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (pixels, width, height) : nil
    }

    /// Variance of the 4-neighbour Laplacian over the central 80% of the frame. Low = blurry.
    static func laplacianVariance(_ pixels: [UInt8], width: Int, height: Int) -> Double {
        let x0 = max(1, width / 10)
        let x1 = min(width - 1, width - width / 10)
        let y0 = max(1, height / 10)
        let y1 = min(height - 1, height - height / 10)
        guard x1 - x0 > 2, y1 - y0 > 2 else { return 0 }

        var values = [Float]()
        values.reserveCapacity((x1 - x0) * (y1 - y0))
        pixels.withUnsafeBufferPointer { p in
            for y in y0..<y1 {
                let row = y * width
                for x in x0..<x1 {
                    let i = row + x
                    let sum = Int(p[i - 1]) + Int(p[i + 1]) + Int(p[i - width]) + Int(p[i + width]) - 4 * Int(p[i])
                    values.append(Float(sum))
                }
            }
        }
        return Double(variance(values))
    }

    static func standardDeviation(_ pixels: [UInt8]) -> Double {
        guard !pixels.isEmpty else { return 0 }
        var floats = [Float](repeating: 0, count: pixels.count)
        vDSP_vfltu8(pixels, 1, &floats, 1, vDSP_Length(pixels.count))
        return Double(sqrt(max(0, variance(floats))))
    }

    private static func variance(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        var mean: Float = 0
        var meanSquare: Float = 0
        vDSP_meanv(values, 1, &mean, vDSP_Length(values.count))
        vDSP_measqv(values, 1, &meanSquare, vDSP_Length(values.count))
        return max(0, meanSquare - mean * mean)
    }

    /// Average luminance 0...1 through `CIAreaAverage`.
    func averageLuminance(_ image: CGImage) -> Double? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent)
        ]), let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &bitmap, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let r = Double(bitmap[0]) / 255
        let g = Double(bitmap[1]) / 255
        let b = Double(bitmap[2]) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

/// Guards a continuation against PhotoKit calling the handler more than once.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
