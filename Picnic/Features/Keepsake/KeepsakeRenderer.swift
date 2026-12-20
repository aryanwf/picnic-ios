import CoreImage
import Photos
import SwiftUI
import UIKit

/// Film look and rendering helpers for Keepsake cards.
enum KeepsakeRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// An instant-film look: `CIPhotoEffectInstant` plus a soft vignette. Returns the input if a filter is missing.
    static func filmLook(_ image: UIImage) -> UIImage {
        guard let input = CIImage(image: image),
              let instant = CIFilter(name: "CIPhotoEffectInstant") else { return image }
        instant.setValue(input, forKey: kCIInputImageKey)
        var output = instant.outputImage ?? input

        if let vignette = CIFilter(name: "CIVignette") {
            vignette.setValue(output, forKey: kCIInputImageKey)
            vignette.setValue(0.9, forKey: kCIInputIntensityKey)
            vignette.setValue(max(input.extent.width, input.extent.height) * 0.6, forKey: kCIInputRadiusKey)
            output = vignette.outputImage ?? output
        }

        guard let cgImage = ciContext.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Renders a card to a 3x bitmap (1080 px wide).
    @MainActor
    static func render(template: KeepsakeTemplate, content: KeepsakeContent, scale: CGFloat = 3) -> UIImage? {
        let renderer = ImageRenderer(content: KeepsakeCardView(template: template, content: content))
        renderer.scale = scale
        renderer.isOpaque = true
        return renderer.uiImage
    }

    /// Saves an image to the photo library.
    static func saveToPhotos(_ image: UIImage) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}
