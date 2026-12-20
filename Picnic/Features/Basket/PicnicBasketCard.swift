import SwiftData
import SwiftUI

/// The Today hero: today's basket with progress and a Start button.
struct PicnicBasketCard: View {
    let basket: DayBasket?
    /// Today's progress, counted with the swiper's own rule (`BasketProgress`).
    let basketProgress: BasketProgress?
    let isBuilding: Bool
    let canRead: Bool
    var onStart: () -> Void
    /// Shown instead of Start/Continue once the basket is finished.
    var onBonusShuffle: () -> Void

    private var total: Int { basketProgress?.total ?? 0 }
    private var done: Int { basketProgress?.done ?? 0 }
    private var remaining: Int { basketProgress?.remaining ?? 0 }
    private var progress: Double { basketProgress?.fraction ?? 0 }
    private var isComplete: Bool { basketProgress?.isFinished ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Today's basket")
                        .picnicLabel()
                    Text(isComplete ? "Basket finished \u{1F389}" : "Picnic Basket")
                        .font(PicnicFont.display(38, italic: isComplete))
                        .foregroundStyle(PicnicColor.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if isComplete, let basketProgress {
                        Text(Self.statsLine(basketProgress))
                            .font(PicnicFont.subheadline.weight(.semibold))
                            .foregroundStyle(PicnicColor.textPrimary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    Text(subtitle)
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: Spacing.sm)
                TabPolaroidStack(assetIDs: Array((basket?.assetIDs ?? []).prefix(3)), size: 58)
            }

            if total > 0 {
                ProgressView(value: progress)
                    .tint(PicnicColor.lime)
                    .accessibilityLabel("\(done) of \(total) sorted")
            }

            AdaptiveButtonRow {
                if isComplete {
                    Button(action: onBonusShuffle) {
                        Label("Bonus shuffle", systemImage: "shuffle")
                    }
                    .buttonStyle(.picnicPrimary(fullWidth: false))
                    .layoutPriority(1)
                } else {
                    Button(action: onStart) {
                        Label(buttonTitle, systemImage: "play.fill")
                    }
                    .buttonStyle(.picnicPrimary(fullWidth: false))
                    .layoutPriority(1)
                    .disabled(basket == nil || basketProgress == nil)
                }

                if basket != nil {
                    NavigationLink {
                        BasketView()
                    } label: {
                        Text("Peek inside")
                    }
                    .buttonStyle(.picnicSecondary(fullWidth: false))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [PicnicColor.violet.opacity(0.55), PicnicColor.aubergineMid.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(RadialGradient(colors: [PicnicColor.lime.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 120))
                        .frame(width: 240, height: 240)
                        .offset(x: 80, y: -90)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(PicnicColor.stroke, lineWidth: 1)
                }
        }
    }

    private var subtitle: String {
        if !canRead { return "Allow photo access to pack your basket." }
        if isBuilding && basket == nil { return "Packing today's basket..." }
        guard basket != nil else { return "Nothing to pack yet. Take some photos!" }
        if isComplete { return "All \(BasketProgress.photos(total)) sorted. Come back tomorrow for a new basket." }
        let minutes = max(1, Int((Double(remaining) * 6 / 60).rounded()))
        return "\(BasketProgress.photos(remaining)) left \u{00B7} about \(minutes) min"
    }

    private var buttonTitle: String {
        done > 0 ? "Continue" : "Start"
    }

    /// Today's basket stats: "12 kept · 8 archived · 41.2 MB to free". Photos already deleted from the
    /// library count as archived (that's how they left).
    static func statsLine(_ progress: BasketProgress) -> String {
        var parts = ["\(progress.kept.formatted()) kept", "\((progress.archived + progress.removed).formatted()) archived"]
        if progress.archivedBytes > 0 {
            parts.append("\(ByteFormatter.string(progress.archivedBytes)) to free")
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
