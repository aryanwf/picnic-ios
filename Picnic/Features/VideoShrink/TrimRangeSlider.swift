import SwiftUI

/// A two-thumb slider for choosing a trim range. `lower` and `upper` are fractions (0...1).
/// `onScrub` reports the fraction under the thumb being dragged, so a player can follow along.
struct TrimRangeSlider: View {
    @Binding var lower: Double
    @Binding var upper: Double
    var minimumGap: Double = 0.02
    var onScrub: (Double) -> Void = { _ in }

    private let thumbWidth: CGFloat = 16
    private let trackHeight: CGFloat = 40
    private static let space = "trimTrack"

    var body: some View {
        GeometryReader { proxy in
            let usable = max(proxy.size.width - thumbWidth * 2, 1)
            let lowerX = CGFloat(lower) * usable
            let upperX = CGFloat(upper) * usable + thumbWidth

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(PicnicColor.surfaceGlass)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(PicnicColor.stroke, lineWidth: 1))

                Rectangle()
                    .fill(PicnicColor.lime.opacity(0.22))
                    .frame(width: max(upperX - lowerX - thumbWidth, 0))
                    .offset(x: lowerX + thumbWidth)
                Rectangle()
                    .fill(PicnicColor.lime)
                    .frame(width: max(upperX - lowerX - thumbWidth, 0), height: 3)
                    .offset(x: lowerX + thumbWidth, y: -(trackHeight / 2 - 1.5))
                Rectangle()
                    .fill(PicnicColor.lime)
                    .frame(width: max(upperX - lowerX - thumbWidth, 0), height: 3)
                    .offset(x: lowerX + thumbWidth, y: trackHeight / 2 - 1.5)

                thumb(systemImage: "chevron.compact.left")
                    .offset(x: lowerX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in
                                let fraction = Double((value.location.x - thumbWidth / 2) / usable)
                                lower = min(max(0, fraction), upper - minimumGap)
                                onScrub(lower)
                            }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Trim start")
                    .accessibilityValue("\(Int((lower * 100).rounded())) percent")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: lower = min(lower + 0.05, upper - minimumGap)
                        case .decrement: lower = max(lower - 0.05, 0)
                        @unknown default: break
                        }
                    }

                thumb(systemImage: "chevron.compact.right")
                    .offset(x: upperX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in
                                let fraction = Double((value.location.x - thumbWidth * 1.5) / usable)
                                upper = max(min(1, fraction), lower + minimumGap)
                                onScrub(upper)
                            }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Trim end")
                    .accessibilityValue("\(Int((upper * 100).rounded())) percent")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: upper = min(upper + 0.05, 1)
                        case .decrement: upper = max(upper - 0.05, lower + minimumGap)
                        @unknown default: break
                        }
                    }
            }
            .frame(height: trackHeight)
            .coordinateSpace(name: Self.space)
        }
        .frame(height: trackHeight)
    }

    private func thumb(systemImage: String) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(PicnicColor.lime)
            .frame(width: thumbWidth, height: trackHeight)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PicnicColor.onLime)
            }
            .contentShape(Rectangle().inset(by: -10))
    }
}
