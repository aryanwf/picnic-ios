import SwiftUI
import UIKit

/// Card templates for Keepsakes (spec N6).
enum KeepsakeTemplate: String, CaseIterable, Identifiable {
    case polaroid, collage, filmStrip, yearInPhotos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .polaroid: return "Polaroid"
        case .collage: return "Collage"
        case .filmStrip: return "Film strip"
        case .yearInPhotos: return "Year in photos"
        }
    }

    var systemImage: String {
        switch self {
        case .polaroid: return "photo"
        case .collage: return "square.grid.2x2"
        case .filmStrip: return "film"
        case .yearInPhotos: return "calendar"
        }
    }

    /// How many photos the template shows.
    var photoCount: Int {
        switch self {
        case .polaroid: return 1
        case .collage: return 4
        case .filmStrip: return 4
        case .yearInPhotos: return 9
        }
    }

    /// Card size in points. Rendered at 3x, so 360 pt wide gives a 1080 px image.
    var canvasSize: CGSize {
        switch self {
        case .polaroid: return CGSize(width: 360, height: 450)
        case .collage: return CGSize(width: 360, height: 450)
        case .filmStrip: return CGSize(width: 360, height: 640)
        case .yearInPhotos: return CGSize(width: 360, height: 480)
        }
    }
}

/// What a card shows. Images are passed in directly so the card can be rendered with `ImageRenderer`
/// without any environment objects.
struct KeepsakeContent {
    var images: [UIImage]
    var caption: String
    /// A date line such as "May 2023" or "12 photos kept in 2026".
    var subtitle: String
}

enum KeepsakeFont {
    /// A handwritten-style face for polaroid captions. Uses fonts that ship with iOS, with a serif italic fallback.
    static func handwritten(_ size: CGFloat) -> Font {
        for name in ["Noteworthy-Bold", "BradleyHandITCTT-Bold", "MarkerFelt-Wide"] where UIFont(name: name, size: size) != nil {
            return .custom(name, size: size)
        }
        return PicnicFont.display(size, italic: true)
    }
}

/// Draws a Keepsake card at its canvas size.
struct KeepsakeCardView: View {
    let template: KeepsakeTemplate
    let content: KeepsakeContent

    var body: some View {
        Group {
            switch template {
            case .polaroid: PolaroidCard(content: content)
            case .collage: CollageCard(content: content)
            case .filmStrip: FilmStripCard(content: content)
            case .yearInPhotos: YearCard(content: content)
            }
        }
        .frame(width: template.canvasSize.width, height: template.canvasSize.height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Building blocks

/// A photo that fills its frame (cropped), or a soft placeholder.
private struct FilledPhoto: View {
    let photo: UIImage?

    var body: some View {
        GeometryReader { proxy in
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                Rectangle()
                    .fill(LinearGradient(colors: [Color(hex: 0x2A2440), Color(hex: 0x16151A)], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.white.opacity(0.25))
                    }
            }
        }
    }
}

private struct CardWordmark: View {
    var color: Color = Color.white.opacity(0.7)

    var body: some View {
        Text("picnic")
            .font(PicnicFont.ui(14, weight: .semibold))
            .tracking(-0.3)
            .foregroundStyle(color)
    }
}

private struct GlowBackdrop: View {
    var body: some View {
        ZStack {
            Color(hex: 0x0A0A0A)
            RadialGradient(colors: [PicnicColor.violet.opacity(0.65), .clear], center: .topLeading, startRadius: 0, endRadius: 360)
            RadialGradient(colors: [PicnicColor.orchid.opacity(0.35), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 300)
        }
    }
}

private func keepsakePhoto(_ images: [UIImage], _ index: Int) -> UIImage? {
    images.indices.contains(index) ? images[index] : nil
}

// MARK: - Templates

private struct PolaroidCard: View {
    let content: KeepsakeContent

    var body: some View {
        ZStack {
            GlowBackdrop()
            VStack(spacing: 0) {
                FilledPhoto(photo: keepsakePhoto(content.images, 0))
                    .frame(width: 268, height: 268)
                    .overlay(Rectangle().strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
                Text(content.caption.isEmpty ? " " : content.caption)
                    .font(KeepsakeFont.handwritten(26))
                    .foregroundStyle(Color(hex: 0x23222B))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
                    .frame(width: 268, height: 64)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(Color(hex: 0xFCFCF8))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
            .rotationEffect(.degrees(-3))
            .offset(y: -12)

            VStack {
                Spacer()
                HStack {
                    Text(content.subtitle)
                        .font(PicnicFont.display(16, italic: true))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Spacer()
                    CardWordmark()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }
}

private struct CollageCard: View {
    let content: KeepsakeContent

    var body: some View {
        ZStack {
            GlowBackdrop()
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        tile(0)
                        tile(1)
                    }
                    HStack(spacing: 6) {
                        tile(2)
                        tile(3)
                    }
                }
                .frame(width: 320, height: 320)

                Text(content.caption)
                    .font(PicnicFont.display(30, italic: true))
                    .tracking(-0.3)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                HStack {
                    Text(content.subtitle)
                        .font(PicnicFont.ui(13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                    Spacer()
                    CardWordmark(color: PicnicColor.limeRaw)
                }
            }
            .padding(20)
        }
    }

    private func tile(_ index: Int) -> some View {
        FilledPhoto(photo: keepsakePhoto(content.images, index))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct FilmStripCard: View {
    let content: KeepsakeContent
    private let amber = Color(hex: 0xF2A93B)

    var body: some View {
        ZStack {
            Color(hex: 0x0A0A0A)
            VStack(spacing: 14) {
                HStack(spacing: 0) {
                    sprockets
                    VStack(spacing: 8) {
                        ForEach(0..<4, id: \.self) { index in
                            FilledPhoto(photo: keepsakePhoto(content.images, index))
                                .frame(width: 220, height: 116)
                                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                .overlay(alignment: .bottomLeading) {
                                    Text("\(index + 1)A")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(amber)
                                        .padding(4)
                                }
                        }
                    }
                    .padding(.vertical, 10)
                    sprockets
                }
                .background(Color(hex: 0x1B1A1F))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .rotationEffect(.degrees(1.5))

                VStack(spacing: 4) {
                    Text(content.caption)
                        .font(PicnicFont.display(28, italic: true))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    HStack(spacing: 8) {
                        Text(content.subtitle.uppercased())
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(amber)
                        Text("·")
                            .foregroundStyle(Color.white.opacity(0.4))
                        CardWordmark()
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var sprockets: some View {
        VStack(spacing: 9) {
            ForEach(0..<20, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color(hex: 0x0A0A0A))
                    .frame(width: 12, height: 14)
            }
        }
        .frame(width: 30, height: 510)
        .clipped()
    }
}

private struct YearCard: View {
    let content: KeepsakeContent

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x200849), Color(hex: 0x10002E), Color(hex: 0x0A0A0A)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [PicnicColor.violet.opacity(0.5), .clear], center: .top, startRadius: 0, endRadius: 260)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(content.caption)
                        .font(PicnicFont.display(52))
                        .tracking(-1)
                        .foregroundStyle(PicnicColor.limeRaw)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("in photos")
                        .font(PicnicFont.display(26, italic: true))
                        .foregroundStyle(Color.white)
                }
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { column in
                                FilledPhoto(photo: keepsakePhoto(content.images, row * 3 + column))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
                .frame(width: 320, height: 320)
                HStack {
                    Text(content.subtitle)
                        .font(PicnicFont.ui(13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Spacer()
                    CardWordmark(color: PicnicColor.limeRaw)
                }
            }
            .padding(20)
        }
    }
}

#Preview("Keepsake templates") {
    ScrollView {
        VStack(spacing: 24) {
            ForEach(KeepsakeTemplate.allCases) { template in
                KeepsakeCardView(
                    template: template,
                    content: KeepsakeContent(images: [], caption: template == .yearInPhotos ? "2026" : "May '23", subtitle: "May 2023")
                )
            }
        }
        .padding()
    }
    .background(Color.black)
}
