import Photos
import SwiftUI
import UIKit

/// One full-bleed photo card: image, bottom scrim with date, media badges, and (on the top card)
/// a size pill plus KEEP / ARCHIVE / LATER stamps and an edge glow that grow with the drag.
struct SwipeCardView: View {
    let asset: PHAsset
    let image: UIImage?
    let isFavorite: Bool
    /// Drag offset of this card (zero for cards behind the top one).
    var dragOffset: CGSize = .zero
    /// Distance at which a swipe commits.
    var threshold: CGFloat = 110
    var showsStamps: Bool = false
    /// Set only on the top card when videos autoplay (Live Photos then play their motion once too).
    var autoplay: VideoAutoplayController? = nil
    var reduceMotion: Bool = false
    /// Set on the top card to show the size pill above the date. A nil size shows the placeholder.
    var showsSize: Bool = false
    var size: AssetSize? = nil
    /// A smaller copy saved by Video Shrink.
    var isShrunkCopy: Bool = false

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                PicnicColor.surface

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .transition(.opacity)
                } else {
                    ProgressView()
                        .tint(PicnicColor.textSecondary)
                }

                if let autoplay, asset.isVideo {
                    inlineVideo(autoplay, size: proxy.size)
                    if let fraction = autoplay.downloadProgress[asset.localIdentifier],
                       !autoplay.isShowingVideo(for: asset.localIdentifier) {
                        downloadRing(fraction)
                    }
                } else if let autoplay, asset.isLivePhoto, image != nil, let manager = autoplay.manager {
                    LivePhotoMotionView(
                        asset: asset,
                        manager: manager,
                        targetSize: CGSize(width: proxy.size.width * displayScale, height: proxy.size.height * displayScale),
                        allowsNetworkAccess: autoplay.allowsNetworkAccess
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                scrim
                details
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                badges
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

                if let autoplay, asset.isVideo {
                    VideoPlaybackBar(controller: autoplay, assetID: asset.localIdentifier)
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.sm)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    VideoCardControls(controller: autoplay)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                if showsStamps {
                    stamps
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.photoCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.photoCard, style: .continuous)
                    .strokeBorder(PicnicColor.stroke, lineWidth: 1)
            }
            .overlay {
                if showsStamps, let action = dominantAction {
                    RoundedRectangle(cornerRadius: Radius.photoCard, style: .continuous)
                        .strokeBorder(action.color, lineWidth: 4)
                        .shadow(color: action.color.opacity(0.8), radius: 18)
                        .opacity(progress(for: action))
                }
            }
        }
    }

    // MARK: Pieces

    /// The looping video, kept invisible over the poster until its first frame is ready.
    private func inlineVideo(_ autoplay: VideoAutoplayController, size: CGSize) -> some View {
        let id = asset.localIdentifier
        let isShowing = autoplay.isShowingVideo(for: id)
        return InlineVideoLayer(player: autoplay.player(for: id)) { ready in
            autoplay.setReadyForDisplay(ready, for: id)
        }
        .frame(width: size.width, height: size.height)
        .opacity(isShowing ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isShowing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Shown while an iCloud video downloads.
    private func downloadRing(_ fraction: Double) -> some View {
        ProgressRing(progress: max(0.03, fraction), lineWidth: 3, tint: .white, track: .white.opacity(0.25))
            .frame(width: 26, height: 26)
            .padding(10)
            .glassCircle()
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var scrim: some View {
        LinearGradient(
            colors: [Color.black.opacity(0), Color.black.opacity(0.15), Color.black.opacity(0.7)],
            startPoint: .center,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsSize {
                SizePill(text: size?.text, hint: size?.hint)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
            if let date = asset.creationDate {
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(PicnicFont.display(30, italic: true, relativeTo: .title))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(date.formatted(.dateTime.year().hour().minute()))
                    .font(PicnicFont.footnote)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(Spacing.lg)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: Spacing.xs) {
            if isFavorite {
                badge(systemImage: "heart.fill", text: nil, tint: PicnicColor.favorite)
            }
            if asset.isVideo {
                badge(systemImage: "play.fill", text: Self.durationString(asset.duration), tint: .white)
                if isShrunkCopy {
                    badge(systemImage: "arrow.down.right.and.arrow.up.left", text: "SHRUNK", tint: .white)
                        .accessibilityLabel("Shrunk copy")
                }
            } else if asset.isLivePhoto {
                badge(systemImage: "livephoto", text: "LIVE", tint: .white)
            }
            if asset.isBurst {
                badge(systemImage: "square.stack.3d.down.right", text: "BURST", tint: .white)
            }
            if asset.isScreenshot {
                badge(systemImage: "camera.viewfinder", text: nil, tint: .white)
            }
        }
        .padding(Spacing.md)
    }

    private func badge(systemImage: String, text: String?, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            if let text {
                Text(text)
                    .monospacedDigit()
            }
        }
        .font(PicnicFont.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
        .environment(\.colorScheme, .dark)
    }

    private var stamps: some View {
        ZStack {
            stamp(.keep, rotation: -14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 56)
                .padding(.leading, 28)
            stamp(.archive, rotation: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 56)
                .padding(.trailing, 28)
            stamp(.later, rotation: 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, showsSize ? 150 : 120)
        }
        .allowsHitTesting(false)
    }

    private func stamp(_ action: SwipeAction, rotation: Double) -> some View {
        let value = progress(for: action)
        return Text(action.stampText)
            .font(PicnicFont.ui(34, weight: .bold, relativeTo: .largeTitle))
            .tracking(2)
            .foregroundStyle(action.color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(action.color, lineWidth: 4)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.25))
            )
            .rotationEffect(.degrees(rotation))
            .scaleEffect(0.6 + 0.6 * value)
            .opacity(value)
    }

    // MARK: Drag math

    private func progress(for action: SwipeAction) -> Double {
        switch action {
        case .keep:
            return Double(max(0, min(1, dragOffset.width / threshold)))
        case .archive:
            return Double(max(0, min(1, -dragOffset.width / threshold)))
        case .later:
            guard -dragOffset.height > abs(dragOffset.width) else { return 0 }
            return Double(max(0, min(1, -dragOffset.height / threshold)))
        }
    }

    private var dominantAction: SwipeAction? {
        let candidates: [SwipeAction] = [.keep, .archive, .later]
        let best = candidates.max { progress(for: $0) < progress(for: $1) }
        guard let best, progress(for: best) > 0.05 else { return nil }
        return best
    }

    static func durationString(_ duration: TimeInterval) -> String {
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Play/pause and mute buttons in the top-leading corner of a playing video card. Being real buttons,
/// they win over the card's tap (full screen), double-tap, long-press and drag gestures.
private struct VideoCardControls: View {
    let controller: VideoAutoplayController
    @AppStorage(AppSettings.Key.videoMuted) private var muted = true

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Button {
                Haptics.selection()
                controller.togglePause()
            } label: {
                Image(systemName: controller.isUserPaused ? "play.fill" : "pause.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(controller.isUserPaused ? "Play" : "Pause")

            Button {
                Haptics.selection()
                muted.toggle()
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(muted ? "Unmute" : "Mute")
        }
        .buttonStyle(.picnicIcon(tint: .white, size: 36))
        .environment(\.colorScheme, .dark)
        .padding(Spacing.md)
    }
}

/// Thin playback-position bar along the bottom of a playing video card.
private struct VideoPlaybackBar: View {
    let controller: VideoAutoplayController
    let assetID: String

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule()
                    .fill(Color.white)
                    .frame(width: proxy.size.width * controller.progress(for: assetID))
            }
        }
        .frame(height: 3)
        .opacity(controller.isShowingVideo(for: assetID) ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
