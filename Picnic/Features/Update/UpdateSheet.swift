import SwiftUI

/// The update sheet. Shows release details, then the live pipeline, then either the "installed" screen
/// or the failure screen, depending on `UpdateManager.installState`.
struct UpdateSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let updater = UpdateManager.shared

        NavigationStack {
            ZStack {
                switch updater.installState {
                case .idle:
                    UpdateDetailsView()
                        .transition(.opacity)
                case .running:
                    UpdateProgressView()
                        .transition(.opacity)
                case .installed:
                    UpdateInstalledView()
                        .transition(.opacity)
                case .failed(let error):
                    UpdateFailureView(error: error)
                        .transition(.opacity)
                }
            }
            .picnicAnimation(Motion.smooth, value: updater.installState)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .picnicBackground(animated: false)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !updater.installState.isRunning {
                        Button("Close") { dismiss() }
                            .foregroundStyle(PicnicColor.textPrimary)
                    }
                }
            }
        }
        .interactiveDismissDisabled(updater.installState.isRunning || updater.installState == .installed)
        .presentationDragIndicator(.visible)
        .tint(PicnicColor.lime)
    }
}

// MARK: - Details

struct UpdateDetailsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let updater = UpdateManager.shared

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let manifest = updater.manifest {
                    header(manifest, isNewer: manifest.isNewerThanRunningApp)
                    metadata(manifest)
                    notes(manifest)
                } else {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("No update info yet")
                            .picnicDisplay(34)
                        Text("Check GitHub for the latest build.")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
                EnvironmentNotice(environment: updater.environment)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.md)
            .padding(.bottom, 140)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.sm) {
                if updater.manifest != nil {
                    Button {
                        Haptics.impact(.medium)
                        updater.startUpdate()
                    } label: {
                        Label("Update now", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.picnicPrimary)
                    .disabled(updater.isChecking)
                } else {
                    Button {
                        Task { await updater.checkForUpdates(userInitiated: true) }
                    } label: {
                        Text(updater.isChecking ? "Checking…" : "Check for updates")
                    }
                    .buttonStyle(.picnicPrimary)
                    .disabled(updater.isChecking)
                }
                Button("Not now") { dismiss() }
                    .buttonStyle(.picnicSecondary)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.sm)
            .background(.ultraThinMaterial)
        }
    }

    private func header(_ manifest: UpdateManifest, isNewer: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(isNewer ? "New version" : "Latest build")
                .font(PicnicFont.label)
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(PicnicColor.lime)
            Text("Picnic \(manifest.version)")
                .picnicDisplay(48)
            Text("Build \(manifest.build) · you have \(LocalVersion.display)")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
        }
    }

    private func metadata(_ manifest: UpdateManifest) -> some View {
        HStack(spacing: Spacing.sm) {
            MetaPill(systemImage: "shippingbox", text: manifest.sizeText)
            if let date = manifest.publishedDate {
                MetaPill(systemImage: "calendar", text: date.formatted(date: .abbreviated, time: .shortened))
            }
            if let commit = manifest.shortCommit {
                MetaPill(systemImage: "number", text: commit)
            }
        }
    }

    private func notes(_ manifest: UpdateManifest) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("What's new")
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                let sections = manifest.noteSections
                if sections.isEmpty {
                    Text("No release notes for this build.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                } else {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            if let title = section.title {
                                Text(title)
                                    .font(PicnicFont.subheadline)
                                    .foregroundStyle(PicnicColor.lime)
                                    .padding(.top, section.id == 0 ? 0 : Spacing.xs)
                            }
                            ForEach(Array(section.items.enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .top, spacing: Spacing.xs) {
                                    Circle()
                                        .fill(PicnicColor.lime)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 8)
                                    Text(UpdateManifest.markdown(line))
                                        .font(PicnicFont.callout)
                                        .foregroundStyle(PicnicColor.textPrimary)
                                        .tint(PicnicColor.lime)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MetaPill: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(PicnicFont.caption)
            .foregroundStyle(PicnicColor.textSecondary)
            .lineLimit(1)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .glassCapsule()
    }
}

/// Explains up front when an in-place update can't work here.
struct EnvironmentNotice: View {
    let environment: LiveContainerEnvironment

    var body: some View {
        switch environment.status {
        case .detected:
            EmptyView()
        case .notDetected:
            notice(
                icon: "exclamationmark.triangle",
                title: "Not running in LiveContainer",
                text: "In-app install needs LiveContainer. You can still download the IPA from the failure screen's options."
            )
        case .multitask:
            notice(
                icon: "rectangle.split.2x1",
                title: "Multitask window",
                text: "Open Picnic full screen from LiveContainer to update in place."
            )
        }
    }

    private func notice(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: icon)
                .foregroundStyle(PicnicColor.coral)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PicnicFont.subheadline.weight(.semibold))
                    .foregroundStyle(PicnicColor.textPrimary)
                Text(text)
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: Radius.md, padding: Spacing.sm)
    }
}

// MARK: - Progress

struct UpdateProgressView: View {
    var body: some View {
        let updater = UpdateManager.shared

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Updating")
                        .font(PicnicFont.label)
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .foregroundStyle(PicnicColor.lime)
                    Text("Picnic \(updater.manifest?.version ?? "")")
                        .picnicDisplay(40)
                    Text("Keep Picnic open until it's done.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        ForEach(UpdateStep.allCases.filter { $0 != .relaunch }) { step in
                            StepRow(
                                step: step,
                                state: state(for: step, updater: updater),
                                progress: updater.currentStep == step ? updater.stepProgress : nil,
                                detail: updater.currentStep == step ? updater.stepDetail : nil
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                LogTail(lines: Array(updater.log.lines.suffix(6)))
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            if updater.canCancel {
                Button("Cancel") {
                    Haptics.warning()
                    updater.cancelUpdate()
                }
                .buttonStyle(.picnicSecondary)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.sm)
            }
        }
    }

    private func state(for step: UpdateStep, updater: UpdateManager) -> StepRow.Phase {
        if updater.completedSteps.contains(step) { return .done }
        if updater.currentStep == step { return .active }
        return .pending
    }
}

struct StepRow: View {
    enum Phase { case pending, active, done, failed }

    let step: UpdateStep
    let state: Phase
    var progress: Double?
    var detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            ZStack {
                switch state {
                case .done:
                    Circle().fill(PicnicColor.lime)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                case .active:
                    if let progress {
                        ProgressRing(progress: progress, lineWidth: 3)
                    } else {
                        ProgressView().controlSize(.small).tint(PicnicColor.lime)
                    }
                case .failed:
                    Circle().fill(PicnicColor.archive)
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PicnicColor.onLime)
                case .pending:
                    Circle().strokeBorder(PicnicColor.stroke, lineWidth: 1.5)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(step.title)
                        .font(PicnicFont.subheadline.weight(state == .active ? .semibold : .regular))
                        .foregroundStyle(state == .pending ? PicnicColor.textTertiary : PicnicColor.textPrimary)
                    Spacer(minLength: 0)
                    if state == .active, let progress {
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(PicnicFont.caption.monospacedDigit())
                            .foregroundStyle(PicnicColor.textSecondary)
                            .contentTransition(.numericText())
                    }
                }
                if let detail {
                    Text(detail)
                        .font(PicnicFont.caption.monospacedDigit())
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct LogTail: View {
    let lines: [UpdateLog.Line]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                Text(line.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(line.level == .error ? PicnicColor.archive : PicnicColor.textSecondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: Radius.sm, padding: Spacing.sm)
    }
}

// MARK: - Installed

struct UpdateInstalledView: View {
    var body: some View {
        let updater = UpdateManager.shared

        VStack(spacing: Spacing.lg) {
            Spacer()
            ZStack {
                Circle()
                    .fill(PicnicColor.lime)
                    .frame(width: 96, height: 96)
                    .shadow(color: PicnicColor.lime.opacity(0.4), radius: 30)
                Image(systemName: "checkmark")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(PicnicColor.onLime)
            }
            VStack(spacing: Spacing.sm) {
                Text("Update installed")
                    .picnicDisplay(40)
                    .multilineTextAlignment(.center)
                Text("Tap Picnic in LiveContainer to finish.")
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text("Picnic will close and LiveContainer will open its app list. When you tap Picnic there, LiveContainer prepares and signs version \(updater.manifest?.displayVersion ?? "") and opens it with all your data.")
                    .font(PicnicFont.callout)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Spacing.lg)
            Spacer()
            Button {
                Haptics.impact(.medium)
                updater.relaunchIntoLiveContainer()
            } label: {
                Label("Restart LiveContainer", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.picnicPrimary)
            .padding(.horizontal, Spacing.screen)
            Text("Don't open Picnic from a Shortcut or another app for this first launch, since those skip signing.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.md)
        }
    }
}
