import SwiftUI

/// First-run flow (spec §6.1). Stub: welcome, then privacy, then photo access.
/// TODO(onboarding): "Your life in photos" year chart, reminder time, smart analysis opt-in.
struct OnboardingView: View {
    var onFinish: () -> Void

    @Environment(PhotoLibraryService.self) private var photos
    @State private var step: Step = .welcome

    enum Step: Int, CaseIterable {
        case welcome, privacy, photoAccess
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            content
                .id(step)
                .picnicTransition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                              removal: .move(edge: .leading).combined(with: .opacity)))
            Spacer()
            actions
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.bottom, Spacing.lg)
        .picnicBackground()
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            VStack(spacing: Spacing.md) {
                Wordmark(size: 32, color: PicnicColor.lime)
                Text("Your memories deserve a picnic.")
                    .picnicDisplay(52)
                    .multilineTextAlignment(.center)
            }
        case .privacy:
            VStack(spacing: Spacing.md) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(PicnicColor.lime)
                Text("Nothing leaves your iPhone.")
                    .picnicDisplay(44)
                    .multilineTextAlignment(.center)
                Text("No cloud, no tracking, no ads. Picnic sorts everything on device.")
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        case .photoAccess:
            VStack(spacing: Spacing.md) {
                Image(systemName: "photo.stack")
                    .font(.system(size: 48))
                    .foregroundStyle(PicnicColor.lime)
                Text("Let's open your library.")
                    .picnicDisplay(44)
                    .multilineTextAlignment(.center)
                Text(accessMessage)
                    .font(PicnicFont.body)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var accessMessage: String {
        switch photos.authorization {
        case .authorized: return "All set. Your photos stay on this iPhone."
        case .limited: return "You've shared some photos. You can add more any time in Settings."
        case .denied, .restricted: return "Photo access is off. Turn it on in the Settings app to start sorting."
        case .notDetermined: return "Picnic needs full access to help you sort and clean up."
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch step {
        case .welcome:
            Button("Let's go") { advance(to: .privacy) }
                .buttonStyle(.picnicPrimary)
        case .privacy:
            Button("Sounds good") { advance(to: .photoAccess) }
                .buttonStyle(.picnicPrimary)
        case .photoAccess:
            if photos.authorization.canRead {
                Button("Start sorting") {
                    Haptics.success()
                    onFinish()
                }
                .buttonStyle(.picnicPrimary)
            } else {
                VStack(spacing: Spacing.sm) {
                    Button("Allow photo access") {
                        Task { await photos.requestAuthorization() }
                    }
                    .buttonStyle(.picnicPrimary)
                    Button("Not now") { onFinish() }
                        .buttonStyle(.picnicSecondary)
                }
            }
        }
    }

    private func advance(to next: Step) {
        Haptics.selection()
        withPicnicAnimation(Motion.card) {
            step = next
        }
    }
}

#Preview {
    OnboardingView {}
        .environment(PhotoLibraryService())
        .preferredColorScheme(.dark)
}
