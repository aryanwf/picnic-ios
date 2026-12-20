import AVKit
import Photos
import SwiftUI
import UIKit

/// Full-screen viewer: pinch to zoom, drag to pan, double-tap to toggle zoom, swipe down to close.
/// A size pill sits at the top. Videos play inline, from `startTime` when the card was already playing; `onClose` gets the final position.
struct PhotoZoomView: View {
    let asset: PHAsset
    var startTime: CMTime? = nil
    var onClose: ((CMTime) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.Key.showFileSizes) private var showFileSizes = true

    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero

    private let maxScale: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                } else if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(scale * pinch)
                        .offset(x: offset.width + pan.width, y: offset.height + pan.height)
                        .gesture(zoomGesture(in: proxy.size))
                        .onTapGesture(count: 2) {
                            withAnimation(Motion.resolve(Motion.card, reduceMotion: reduceMotion)) {
                                if scale > 1 {
                                    scale = 1
                                    offset = .zero
                                } else {
                                    scale = 2.5
                                }
                            }
                        }
                        .accessibilityLabel("Photo")
                        .accessibilityAddTraits(.isImage)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .overlay(alignment: .topLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.picnicIcon(tint: .white, size: 44))
                .padding(Spacing.md)
                .accessibilityLabel("Close")
            }
            .overlay(alignment: .top) {
                if showFileSizes {
                    let size = AssetSizeProvider.shared.size(for: asset.localIdentifier)
                    SizePill(text: size?.text, hint: size?.hint)
                        .padding(.top, Spacing.md + 10)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(size.map { "Size, \($0.spokenText)" } ?? "Size loading")
                }
            }
            .task(id: asset.localIdentifier) {
                _ = await AssetSizeProvider.shared.size(of: asset)
            }
            .task(id: asset.localIdentifier) {
                await load(size: proxy.size)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .onDisappear {
            if let player {
                player.pause()
                let time = player.currentTime()
                if time.isValid && time.isNumeric {
                    onClose?(time)
                }
            }
        }
    }

    private func zoomGesture(in size: CGSize) -> some Gesture {
        let magnify = MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                let newScale = min(maxScale, max(1, scale * value.magnification))
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    scale = newScale
                    if newScale == 1 {
                        offset = .zero
                    } else {
                        offset = clamped(offset, scale: newScale, in: size)
                    }
                }
            }

        let drag = DragGesture()
            .updating($pan) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                if scale <= 1 {
                    if value.translation.height > 120 {
                        dismiss()
                    }
                    return
                }
                let moved = CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height)
                withAnimation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion)) {
                    offset = clamped(moved, scale: scale, in: size)
                }
            }

        return magnify.simultaneously(with: drag)
    }

    private func clamped(_ value: CGSize, scale: CGFloat, in size: CGSize) -> CGSize {
        let maxX = size.width * (scale - 1) / 2
        let maxY = size.height * (scale - 1) / 2
        return CGSize(
            width: min(maxX, max(-maxX, value.width)),
            height: min(maxY, max(-maxY, value.height))
        )
    }

    private func load(size: CGSize) async {
        if asset.isVideo {
            if let item = await playerItem() {
                let newPlayer = AVPlayer(playerItem: item)
                start(newPlayer)
                player = newPlayer
                return
            }
        }
        let pixels = CGSize(width: size.width * displayScale * 2, height: size.height * displayScale * 2)
        image = await photos.image(for: asset, targetSize: pixels, contentMode: .aspectFit, fast: true)
        if let sharp = await photos.image(for: asset, targetSize: pixels, contentMode: .aspectFit) {
            image = sharp
        }
    }

    /// Synchronous on purpose: it picks the completion-free `seek`, which is safe before the item is ready.
    private func start(_ player: AVPlayer) {
        if let startTime, startTime.isValid, startTime.isNumeric, CMTimeGetSeconds(startTime) > 0 {
            player.seek(to: startTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
    }

    private func playerItem() async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        let manager = photos.imageManager
        let target = asset
        return await withCheckedContinuation { (continuation: CheckedContinuation<AVPlayerItem?, Never>) in
            manager.requestPlayerItem(forVideo: target, options: options) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }
}
