import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Samples a photo's average color with Core Image (`CIAreaAverage`) so the background glow can match the card.
enum PhotoTint {
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .useSoftwareRenderer: false])

    /// The average color of `image`, or nil if it cannot be read. Safe to call off the main thread.
    static func averageColor(of image: UIImage) -> UIColor? {
        let input: CIImage
        if let cgImage = image.cgImage {
            input = CIImage(cgImage: cgImage)
        } else if let ciImage = image.ciImage {
            input = ciImage
        } else {
            return nil
        }
        guard !input.extent.isEmpty, !input.extent.isInfinite else { return nil }

        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        context.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        return UIColor(
            red: CGFloat(bitmap[0]) / 255,
            green: CGFloat(bitmap[1]) / 255,
            blue: CGFloat(bitmap[2]) / 255,
            alpha: 1
        )
    }

    /// Turns an average color (usually muddy) into a glow color: keeps the hue, lifts saturation and brightness.
    /// `muted` (Gentle Mode) keeps it softer.
    static func glowColor(from color: UIColor, muted: Bool = false) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return PicnicColor.glowViolet
        }
        let boostedSaturation = muted ? min(0.45, saturation * 1.1) : min(0.95, max(0.35, saturation * 1.6))
        let boostedBrightness = muted ? min(0.6, max(0.35, brightness)) : min(0.95, max(0.55, brightness * 1.35))
        return Color(hue: Double(hue), saturation: Double(boostedSaturation), brightness: Double(boostedBrightness))
    }
}
