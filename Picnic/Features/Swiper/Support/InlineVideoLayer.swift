import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Renders an `AVPlayer` through a bare `AVPlayerLayer` (aspect fill, no controls), unlike `VideoPlayer`.
/// `onReadyForDisplay` reports the layer's `isReadyForDisplay`, so the poster can stay up until the first frame.
struct InlineVideoLayer: UIViewRepresentable {
    let player: AVPlayer?
    var onReadyForDisplay: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.onReadyChange = onReadyForDisplay
        view.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.onReadyChange = onReadyForDisplay
        if view.player !== player {
            view.player = player
        }
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) {
        view.onReadyChange = nil
        view.player = nil
    }
}

/// A `UIView` backed by an `AVPlayerLayer`.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var onReadyChange: ((Bool) -> Void)?

    private var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    private var readyObservation: AnyCancellable?

    var player: AVPlayer? {
        get { playerLayer?.player }
        set { playerLayer?.player = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        playerLayer?.videoGravity = .resizeAspectFill
        readyObservation = playerLayer?
            .publisher(for: \.isReadyForDisplay, options: [.initial, .new])
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in
                self?.onReadyChange?(ready)
            }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
