import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import UIKit

/// Settings for a Rewind reel.
struct RewindOptions: Sendable {
    /// 9:16 portrait.
    var size = CGSize(width: 1080, height: 1920)
    var fps: Int32 = 30
    var secondsPerPhoto: Double = 1.5
    var crossfadeSeconds: Double = 0.3
    /// Shown on a serif title card before the photos. Nil skips the card.
    var title: String?
    var subtitle: String?
    var titleSeconds: Double = 2.0

    func estimatedDuration(photoCount: Int) -> Double {
        Double(photoCount) * secondsPerPhoto + (title == nil ? 0 : titleSeconds)
    }
}

enum RewindError: LocalizedError {
    case noPhotos
    case writer(String)

    var errorDescription: String? {
        switch self {
        case .noPhotos: return "There are no photos to put in this Rewind."
        case .writer(let message): return "Couldn't make the video (\(message))."
        }
    }
}

/// Builds a slideshow video with Ken Burns pans and cross-fades using `AVAssetWriter`.
/// Photos are loaded one at a time through `loadImage`, so memory stays flat for long reels.
enum RewindComposer {
    typealias ImageLoader = @Sendable (Int) async -> CGImage?
    typealias ProgressHandler = @Sendable (Double) -> Void

    static func compose(
        photoCount: Int,
        options: RewindOptions,
        loadImage: ImageLoader,
        progress: ProgressHandler
    ) async throws -> URL {
        guard photoCount > 0 else { throw RewindError.noPhotos }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Picnic-Rewind-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        let writer = try FrameWriter(url: url, size: options.size, fps: options.fps)

        let size = options.size
        let fps = Double(options.fps)
        let photoFrames = max(Int((options.secondsPerPhoto * fps).rounded()), 2)
        let titleFrames = max(Int((options.titleSeconds * fps).rounded()), 2)
        let fadeFrames = min(max(Int((options.crossfadeSeconds * fps).rounded()), 1), photoFrames / 2)

        let titleImage: CGImage? = options.title.flatMap { renderTitleCard(title: $0, subtitle: options.subtitle, size: size) }
        let hasTitle = titleImage != nil
        let segmentCount = photoCount + (hasTitle ? 1 : 0)
        let totalFrames = photoCount * photoFrames + (hasTitle ? titleFrames : 0)

        func photoIndex(forSegment segment: Int) -> Int { segment - (hasTitle ? 1 : 0) }

        do {
            var current: CGImage?
            if hasTitle {
                current = titleImage
            } else {
                current = await loadImage(0)
            }
            var written = 0

            for segment in 0..<segmentCount {
                let isTitle = hasTitle && segment == 0
                let index = photoIndex(forSegment: segment)
                var next: CGImage?
                if segment + 1 < segmentCount {
                    next = await loadImage(photoIndex(forSegment: segment + 1))
                }
                let nextImage = next
                let frames = isTitle ? titleFrames : photoFrames

                for frame in 0..<frames {
                    try Task.checkCancellation()
                    let t = Double(frame) / Double(frames - 1)
                    let currentImage = current
                    try await writer.append { ctx in
                        ctx.setFillColor(UIColor.black.cgColor)
                        ctx.fill(CGRect(origin: .zero, size: size))
                        if let currentImage {
                            if isTitle {
                                ctx.setAlpha(CGFloat(min(1, Double(frame) / 12)))
                                ctx.draw(currentImage, in: CGRect(origin: .zero, size: size))
                                ctx.setAlpha(1)
                            } else {
                                drawKenBurns(currentImage, in: ctx, size: size, progress: t, index: index, alpha: 1)
                            }
                        }
                        let fadeStart = frames - fadeFrames
                        if let nextImage, frame >= fadeStart {
                            let alpha = CGFloat(frame - fadeStart + 1) / CGFloat(fadeFrames + 1)
                            drawKenBurns(nextImage, in: ctx, size: size, progress: 0, index: index + 1, alpha: alpha)
                        }
                    }
                    written += 1
                    if written % 5 == 0 {
                        progress(Double(written) / Double(totalFrames))
                    }
                }
                current = nextImage
            }

            try await writer.finish()
            progress(1)
            return url
        } catch {
            writer.cancel()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    // MARK: Drawing

    private static func ease(_ t: Double) -> Double {
        t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    /// Draws `image` covering the frame, slowly zooming and panning. Even photos zoom in, odd ones zoom out,
    /// and the pan direction rotates so consecutive photos feel different.
    static func drawKenBurns(_ image: CGImage, in ctx: CGContext, size: CGSize, progress t: Double, index: Int, alpha: CGFloat) {
        let iw = CGFloat(image.width)
        let ih = CGFloat(image.height)
        guard iw > 0, ih > 0 else { return }
        let cover = max(size.width / iw, size.height / ih)
        let e = CGFloat(ease(max(0, min(1, t))))
        let zoomIn = index % 2 == 0
        let zoom: CGFloat = zoomIn ? 1.0 + 0.14 * e : 1.14 - 0.14 * e
        let w = iw * cover * zoom
        let h = ih * cover * zoom

        let directions: [(CGFloat, CGFloat)] = [(-1, 0.4), (1, -0.4), (0.4, 1), (-0.4, -1)]
        let direction = directions[((index % 4) + 4) % 4]
        let slackX = max(0, w - size.width) / 2
        let slackY = max(0, h - size.height) / 2
        let travel = (2 * e - 1) * 0.85
        let offsetX = direction.0 * slackX * travel
        let offsetY = direction.1 * slackY * travel

        let rect = CGRect(
            x: (size.width - w) / 2 + offsetX,
            y: (size.height - h) / 2 + offsetY,
            width: w,
            height: h
        )
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: rect)
        ctx.restoreGState()
    }

    /// The serif title card: violet glow on black, Instrument Serif title, small "picnic" wordmark.
    static func renderTitleCard(title: String, subtitle: String?, size: CGSize) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            let cg = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()

            UIColor(hex: 0x0A0A0A).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let glowColors = [UIColor(hex: 0x7438FF, alpha: 0.75).cgColor, UIColor(hex: 0x10002E, alpha: 0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 1]) {
                cg.drawRadialGradient(
                    gradient,
                    startCenter: CGPoint(x: size.width * 0.3, y: size.height * 0.3), startRadius: 0,
                    endCenter: CGPoint(x: size.width * 0.3, y: size.height * 0.3), endRadius: size.width * 1.0,
                    options: []
                )
            }
            let orchid = [UIColor(hex: 0xE89EFA, alpha: 0.35).cgColor, UIColor(hex: 0xE89EFA, alpha: 0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: orchid, locations: [0, 1]) {
                cg.drawRadialGradient(
                    gradient,
                    startCenter: CGPoint(x: size.width * 0.85, y: size.height * 0.8), startRadius: 0,
                    endCenter: CGPoint(x: size.width * 0.85, y: size.height * 0.8), endRadius: size.width * 0.7,
                    options: []
                )
            }

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping

            let titleFont = UIFont(name: PicnicFont.Name.serifItalic, size: 132) ?? UIFont.italicSystemFont(ofSize: 120)
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
                .kern: -1.5
            ]
            let maxWidth = size.width - 140
            let titleString = NSAttributedString(string: title, attributes: titleAttributes)
            let titleBounds = titleString.boundingRect(
                with: CGSize(width: maxWidth, height: size.height * 0.6),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

            var subtitleString: NSAttributedString?
            var subtitleHeight: CGFloat = 0
            if let subtitle, !subtitle.isEmpty {
                let subtitleFont = UIFont(name: PicnicFont.Name.sansMedium, size: 44) ?? UIFont.systemFont(ofSize: 44, weight: .medium)
                let string = NSAttributedString(string: subtitle, attributes: [
                    .font: subtitleFont,
                    .foregroundColor: UIColor.white.withAlphaComponent(0.6),
                    .paragraphStyle: paragraph
                ])
                subtitleString = string
                subtitleHeight = string.boundingRect(
                    with: CGSize(width: maxWidth, height: 400),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                ).height + 28
            }

            let blockHeight = ceil(titleBounds.height) + subtitleHeight
            let top = (size.height - blockHeight) / 2
            titleString.draw(with: CGRect(x: 70, y: top, width: maxWidth, height: ceil(titleBounds.height)), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            if let subtitleString {
                subtitleString.draw(with: CGRect(x: 70, y: top + ceil(titleBounds.height) + 28, width: maxWidth, height: subtitleHeight), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }

            let wordmarkFont = UIFont(name: PicnicFont.Name.sansSemiBold, size: 52) ?? UIFont.systemFont(ofSize: 52, weight: .semibold)
            let wordmark = NSAttributedString(string: "picnic", attributes: [
                .font: wordmarkFont,
                .foregroundColor: UIColor(hex: 0xDAFF1D),
                .paragraphStyle: paragraph,
                .kern: -1
            ])
            wordmark.draw(with: CGRect(x: 0, y: size.height - 220, width: size.width, height: 80), options: [.usesLineFragmentOrigin], context: nil)
        }
        return image.cgImage
    }

    /// An upright `CGImage` from a `UIImage` (PhotoKit images may carry an orientation flag).
    static func uprightCGImage(_ image: UIImage?) -> CGImage? {
        guard let image else { return nil }
        if image.imageOrientation == .up, let cgImage = image.cgImage {
            return cgImage
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: pixelSize))
        }.cgImage
    }
}

/// Wraps the writer, input and pixel buffer adaptor and appends BGRA frames drawn with Core Graphics.
private final class FrameWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int
    private let height: Int
    private let fps: Int32
    private var frameIndex: Int64 = 0

    init(url: URL, size: CGSize, fps: Int32) throws {
        width = Int(size.width)
        height = Int(size.height)
        self.fps = fps

        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: 10_000_000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2
        ]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)

        guard writer.canAdd(input) else { throw RewindError.writer("can't add video input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw RewindError.writer(writer.error?.localizedDescription ?? "can't start writing")
        }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ draw: (CGContext) -> Void) async throws {
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed {
                throw RewindError.writer(writer.error?.localizedDescription ?? "writer failed")
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }

        var maybeBuffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &maybeBuffer)
        } else {
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &maybeBuffer)
        }
        guard let buffer = maybeBuffer else { throw RewindError.writer("no pixel buffer") }

        CVPixelBufferLockBaseAddress(buffer, [])
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) {
            draw(context)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let time = CMTime(value: frameIndex, timescale: fps)
        guard adaptor.append(buffer, withPresentationTime: time) else {
            throw RewindError.writer(writer.error?.localizedDescription ?? "append failed")
        }
        frameIndex += 1
    }

    func finish() async throws {
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            throw RewindError.writer(writer.error?.localizedDescription ?? "finish failed")
        }
    }

    func cancel() {
        if writer.status == .writing {
            writer.cancelWriting()
        }
    }
}
