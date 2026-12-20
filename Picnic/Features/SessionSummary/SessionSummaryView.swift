import SwiftUI

/// End-of-session summary (spec §6.4): kept / archived / favorited counts, bytes ready to free,
/// a light confetti shower when a whole deck is finished (optional in Settings), and a "Review Archive" CTA.
/// Shown by the swiper when a deck ends or the user exits after sorting something.
struct SessionSummaryView: View {
    let stats: SessionSummaryStats
    var onReviewArchive: () -> Void = {}
    var onDone: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @AppStorage(AppSettings.Key.finishConfetti) private var confettiEnabled = true
    @State private var appeared = false

    private var reduceMotion: Bool { systemReduceMotion || gentleMode }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    header
                    countsRow
                    if stats.archived > 0 {
                        bytesCard
                    }
                    if stats.later > 0 {
                        Text("\(stats.later) saved for later. They'll be back another day.")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.top, Spacing.xxl)
                .padding(.bottom, 160)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 24)
            }
            .scrollIndicators(.hidden)

            VStack(spacing: Spacing.sm) {
                Spacer()
                if stats.archived > 0 {
                    Button(action: onReviewArchive) {
                        Label("Review Archive", systemImage: "archivebox")
                    }
                    .buttonStyle(.picnicPrimary)
                    Button("Done", action: onDone)
                        .buttonStyle(.picnicSecondary)
                } else {
                    Button("Done", action: onDone)
                        .buttonStyle(.picnicPrimary)
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.md)

            if stats.deckFinished && stats.sorted > 0 && confettiEnabled {
                ConfettiView(particleCount: 36, duration: 2.2)
                    .opacity(0.8)
                    .ignoresSafeArea()
            }
        }
        .onAppear {
            withAnimation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion).delay(0.05)) {
                appeared = true
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        VStack(spacing: Spacing.xs) {
            Text(headline)
                .picnicDisplay(48, italic: true)
                .multilineTextAlignment(.center)
            Text(stats.deckTitle)
                .picnicLabel()
            VStack(spacing: 0) {
                AnimatedCountLabel(value: stats.sorted)
                    .font(PicnicFont.display(88))
                    .foregroundStyle(PicnicColor.lime)
                Text(stats.sorted == 1 ? "photo sorted" : "photos sorted")
                    .picnicLabel()
            }
            .padding(.top, Spacing.md)
            .accessibilityElement(children: .combine)
        }
    }

    private var headline: String {
        if stats.sorted == 0 { return "See you soon." }
        if stats.deckFinished { return "Deck cleared!" }
        return "Nice picnic."
    }

    private var countsRow: some View {
        HStack(spacing: Spacing.sm) {
            statTile(value: stats.kept, label: "Kept", systemImage: "checkmark", tint: PicnicColor.keep)
            statTile(value: stats.archived, label: "Archived", systemImage: "xmark", tint: PicnicColor.archive)
            statTile(value: stats.favorited, label: "Favorited", systemImage: "heart.fill", tint: PicnicColor.favorite)
        }
    }

    private func statTile(value: Int, label: String, systemImage: String, tint: Color) -> some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
            AnimatedCountLabel(value: value)
                .font(PicnicFont.display(36))
                .foregroundStyle(PicnicColor.textPrimary)
            Text(label)
                .picnicLabel()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
        .glassBackground(cornerRadius: Radius.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }

    private var bytesCard: some View {
        GlassCard {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    AnimatedBytesLabel(bytes: stats.bytesMarked, duration: 1.4)
                        .font(PicnicFont.display(40))
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text("ready to free")
                        .picnicLabel()
                }
                Spacer()
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(PicnicColor.archive)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    SessionSummaryView(stats: .preview)
        .picnicBackground()
        .preferredColorScheme(.dark)
}
