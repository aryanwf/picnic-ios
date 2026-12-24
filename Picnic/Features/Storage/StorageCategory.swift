import SwiftUI

/// Where a byte of the library goes. Each `PHAssetResource` is counted in exactly one category, so a Live Photo's
/// still and its motion land in different rows, and an edited photo's untouched original is split from the
/// version you see.
///
/// The raw values and the case order are part of the on-disk cache (`StorageEntry.bytes` is indexed by
/// `index`), so bump `StorageMeasurer.cacheVersion` when changing either.
enum StorageCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    /// `.pairedVideo`, `.fullSizePairedVideo` and `.adjustmentBasePairedVideo` of Live Photos.
    case livePhotoMotion
    /// `.video`, `.fullSizeVideo` and `.adjustmentBaseVideo`.
    case videos
    /// HEIC / HEIF stills.
    case heicPhotos
    /// JPEG, PNG and every other non-RAW still format.
    case jpegPhotos
    /// RAW and ProRAW (DNG) stills, including the RAW half of RAW+JPEG pairs.
    case rawPhotos
    /// The untouched original `.photo` (and `.adjustmentBasePhoto`) of edited photos, kept so edits can be reverted.
    case editOriginals
    /// Every still of a screenshot.
    case screenshots
    /// Every resource of burst frames that aren't the burst's pick.
    case bursts
    /// Adjustment data, audio and resource types Picnic doesn't recognise.
    case other

    var id: String { rawValue }

    /// Position in `StorageEntry.bytes`.
    var index: Int {
        switch self {
        case .livePhotoMotion: return 0
        case .videos: return 1
        case .heicPhotos: return 2
        case .jpegPhotos: return 3
        case .rawPhotos: return 4
        case .editOriginals: return 5
        case .screenshots: return 6
        case .bursts: return 7
        case .other: return 8
        }
    }

    static let count = 9

    var title: String {
        switch self {
        case .livePhotoMotion: return "Live Photo motion"
        case .videos: return "Videos"
        case .heicPhotos: return "Photos · HEIC"
        case .jpegPhotos: return "Photos · JPEG & PNG"
        case .rawPhotos: return "RAW & ProRAW"
        case .editOriginals: return "Edit originals"
        case .screenshots: return "Screenshots"
        case .bursts: return "Burst extras"
        case .other: return "Other"
        }
    }

    /// One line on what's counted.
    var subtitle: String {
        switch self {
        case .livePhotoMotion: return "The short video inside each Live Photo"
        case .videos: return "Everything you recorded or saved"
        case .heicPhotos: return "High Efficiency stills"
        case .jpegPhotos: return "Most Compatible stills, downloads and saved images"
        case .rawPhotos: return "Big, lossless camera files"
        case .editOriginals: return "Unedited originals kept so edits can be undone"
        case .screenshots: return "Every screenshot you've taken"
        case .bursts: return "Burst frames that aren't the burst's pick"
        case .other: return "Edit data, audio and anything unrecognised"
        }
    }

    var systemImage: String {
        switch self {
        case .livePhotoMotion: return "livephoto"
        case .videos: return "video"
        case .heicPhotos: return "photo"
        case .jpegPhotos: return "photo.on.rectangle"
        case .rawPhotos: return "camera.aperture"
        case .editOriginals: return "slider.horizontal.3"
        case .screenshots: return "camera.viewfinder"
        case .bursts: return "square.stack.3d.down.right"
        case .other: return "ellipsis.circle"
        }
    }

    /// Category colors for the bar and the row dots. They come from the brand palette, plus amber and sky for
    /// the two rows the palette has no free color for.
    var color: Color {
        switch self {
        case .livePhotoMotion: return PicnicColor.limeRaw
        case .videos: return PicnicColor.violet
        case .heicPhotos: return PicnicColor.lavender
        case .jpegPhotos: return PicnicColor.pink
        case .rawPhotos: return PicnicColor.orchid
        case .editOriginals: return PicnicColor.coral
        case .screenshots: return PicnicColor.green
        case .bursts: return Color(hex: 0xFFC46B)
        case .other: return Color(hex: 0x7FB8D9)
        }
    }

    /// The sizes in the item grid are only this part of each item.
    var gridSizeNote: String {
        switch self {
        case .livePhotoMotion: return "Sizes are the motion part only. The still is counted under Photos."
        case .editOriginals: return "Sizes are the kept original only. The edited version is counted under Photos."
        case .videos: return "Sizes include edited versions of videos."
        case .heicPhotos, .jpegPhotos, .rawPhotos: return "Sizes are the still in this format. Live Photo motion and edit originals are counted separately."
        case .screenshots: return "Sizes include the original of edited screenshots."
        case .bursts: return "Sizes are the whole frame."
        case .other: return "Sizes are the leftover parts only (edit data, audio and unknown types)."
        }
    }
}

/// The category's symbol on a soft circle of its color, used by the rows and the grid header.
struct StorageCategoryBadge: View {
    let category: StorageCategory
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: category.systemImage)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(category.color)
            .frame(width: size, height: size)
            .background(Circle().fill(category.color.opacity(0.16)))
            .accessibilityHidden(true)
    }
}
