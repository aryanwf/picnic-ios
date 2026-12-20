import SwiftUI
import UIKit

/// Streak flame + day count.
struct StreakBadge: View {
    let streak: Int
    let isActiveToday: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(
                        isActiveToday
                            ? AnyShapeStyle(LinearGradient(colors: [PicnicColor.limeRaw, PicnicColor.orchid], startPoint: .bottom, endPoint: .top))
                            : AnyShapeStyle(PicnicColor.textTertiary)
                    )
                    .symbolEffect(.bounce, value: streak)
                Text("\(streak)")
                    .font(PicnicFont.display(44))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .contentTransition(.numericText())
                    .monospacedDigit()
            }
            Text(streak == 1 ? "Day streak" : "Days streak")
                .picnicLabel()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(streak) day streak")
    }
}

/// Today's goal ring with the count inside.
struct GoalRing: View {
    let done: Int
    let goal: Int
    var size: CGFloat = 84

    private var progress: Double { goal <= 0 ? 0 : Double(done) / Double(goal) }

    var body: some View {
        VStack(spacing: Spacing.xxs) {
            ZStack {
                ProgressRing(progress: progress, lineWidth: 8)
                if done >= goal && goal > 0 {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.3, weight: .bold))
                        .foregroundStyle(PicnicColor.lime)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    VStack(spacing: 0) {
                        Text("\(done)")
                            .font(PicnicFont.number(size * 0.26))
                            .foregroundStyle(PicnicColor.textPrimary)
                            .contentTransition(.numericText())
                        Text("of \(goal)")
                            .font(PicnicFont.caption)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
            }
            .frame(width: size, height: size)
            Text("Today's goal")
                .picnicLabel()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today's goal: \(done) of \(goal) photos sorted")
    }
}

/// On This Day card: a few thumbnails and how many memories are waiting.
struct OnThisDayCard: View {
    let assetIDs: [String]
    let count: Int
    let oldestYearsAgo: Int?
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack {
                    Text("On this day")
                        .picnicLabel()
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PicnicColor.textTertiary)
                }
                Text(Date.now, format: .dateTime.day().month(.wide))
                    .font(PicnicFont.display(34, italic: true))
                    .foregroundStyle(PicnicColor.textPrimary)

                if count > 0 {
                    HStack(spacing: 6) {
                        ForEach(Array(assetIDs.prefix(4)), id: \.self) { id in
                            TabAssetThumbnail(assetID: id, cornerRadius: 12)
                                .frame(height: 84)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Text(caption)
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.textSecondary)
                } else {
                    Text("No memories from this day yet. Shuffle instead?")
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
    }

    private var caption: String {
        let memories = count == 1 ? "1 memory" : "\(count) memories"
        if let years = oldestYearsAgo, years > 0 {
            return "\(memories), going back \(years) year\(years == 1 ? "" : "s")"
        }
        return memories
    }
}

/// A small quick-deck tile (Shuffle, Screenshots).
struct QuickDeckTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = PicnicColor.lime
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(tint.opacity(0.15)))
                Spacer(minLength: 0)
                Text(title)
                    .font(PicnicFont.display(26))
                    .foregroundStyle(PicnicColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(subtitle)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
            .glassCard()
        }
        .buttonStyle(.plain)
    }
}

/// "Continue where you left off".
struct ContinueCard: View {
    let title: String
    let detail: String
    let progress: Double
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                ZStack {
                    ProgressRing(progress: progress, lineWidth: 5)
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PicnicColor.lime)
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Continue where you left off")
                        .picnicLabel()
                    Text(title)
                        .font(PicnicFont.display(26))
                        .foregroundStyle(PicnicColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(detail)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(PicnicColor.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
        .buttonStyle(.plain)
    }
}

/// Prompt shown when photo access is missing.
struct PhotoAccessPrompt: View {
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 30))
                .foregroundStyle(PicnicColor.lime)
            Text("Picnic needs your photos")
                .font(PicnicFont.display(28))
                .foregroundStyle(PicnicColor.textPrimary)
            Text("Everything stays on this iPhone. No uploads, no tracking.")
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textSecondary)
            if photos.authorization == .notDetermined {
                Button("Allow access") {
                    Task { await photos.requestAuthorization() }
                }
                .buttonStyle(.picnicPrimary(fullWidth: false))
            } else {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.picnicPrimary(fullWidth: false))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// Banner for limited library access.
struct LimitedAccessBanner: View {
    @Environment(PhotoLibraryService.self) private var photos

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "photo.badge.plus")
                .foregroundStyle(PicnicColor.lime)
            Text("Picnic can only see the photos you picked.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
            Spacer(minLength: 0)
            Button("Add more") {
                photos.presentLimitedLibraryPicker()
            }
            .font(PicnicFont.footnote.weight(.semibold))
            .foregroundStyle(PicnicColor.lime)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .glassBackground(cornerRadius: Radius.sm)
    }
}
