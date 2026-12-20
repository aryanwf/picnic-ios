import Photos
import PhotosUI
import SwiftUI
import UIKit

/// Plays a Live Photo's motion once (muted, `.hint` style) as soon as it loads. Used on the top card;
/// the view shows the still frame afterwards, so it can sit over the poster image.
struct LivePhotoMotionView: UIViewRepresentable {
    let asset: PHAsset
    let manager: PHImageManager
    /// In pixels.
    let targetSize: CGSize
    let allowsNetworkAccess: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.isMuted = true
        // The card's own gestures handle touches; this also turns off press-to-play.
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.load(
            asset: asset,
            manager: manager,
            targetSize: targetSize,
            allowsNetworkAccess: allowsNetworkAccess,
            into: view
        )
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {}

    static func dismantleUIView(_ view: PHLivePhotoView, coordinator: Coordinator) {
        view.stopPlayback()
        coordinator.cancel()
    }

    @MainActor
    final class Coordinator {
        private var requestID: PHImageRequestID?
        private weak var manager: PHImageManager?
        private weak var view: PHLivePhotoView?
        private var hasPlayed = false

        func load(
            asset: PHAsset,
            manager: PHImageManager,
            targetSize: CGSize,
            allowsNetworkAccess: Bool,
            into view: PHLivePhotoView
        ) {
            self.manager = manager
            self.view = view
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = allowsNetworkAccess
            requestID = manager.requestLivePhoto(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { [weak self] livePhoto, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                Task { @MainActor [weak self] in
                    self?.show(livePhoto, isDegraded: isDegraded)
                }
            }
        }

        func cancel() {
            if let requestID {
                manager?.cancelImageRequest(requestID)
            }
            requestID = nil
            view = nil
        }

        private func show(_ livePhoto: PHLivePhoto?, isDegraded: Bool) {
            guard let livePhoto, let view, !isDegraded, !hasPlayed else { return }
            hasPlayed = true
            requestID = nil
            view.livePhoto = livePhoto
            view.startPlayback(with: .hint)
        }
    }
}
