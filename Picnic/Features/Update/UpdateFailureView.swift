import SwiftUI
import UIKit

/// Shown when any update step fails: the specific error, the failed step, "Copy details", retry, and
/// fallbacks for installing the IPA another way.
struct UpdateFailureView: View {
    let error: UpdateError

    @State private var copiedItem: String?

    var body: some View {
        let updater = UpdateManager.shared

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                header(updater: updater)

                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(error.message)
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if error.isAuthProblem {
                            Text("Settings › Updates › GitHub token (optional)")
                                .font(PicnicFont.footnote)
                                .foregroundStyle(PicnicColor.lime)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: Spacing.sm) {
                    if error.isRetryable {
                        Button {
                            Haptics.impact(.medium)
                            updater.retry()
                        } label: {
                            Label("Try again", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.picnicPrimary)
                    }
                    if error == .relaunchFailed {
                        Button {
                            updater.relaunchIntoLiveContainer()
                        } label: {
                            Label("Try restarting again", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.picnicPrimary)
                    }
                    Button {
                        updater.copyDiagnostics()
                        markCopied("details")
                    } label: {
                        Label(copiedItem == "details" ? "Copied" : "Copy details", systemImage: copiedItem == "details" ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.picnicSecondary)
                }

                fallbacks(updater: updater)

                NavigationLink {
                    UpdateLogView()
                } label: {
                    HStack {
                        Label("View full update log", systemImage: "list.bullet.rectangle")
                            .font(PicnicFont.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(PicnicColor.textPrimary)
                    .glassCard(cornerRadius: Radius.md, padding: Spacing.md)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xxl)
        }
        .scrollIndicators(.hidden)
    }

    private func header(updater: UpdateManager) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: error == .cancelled ? "xmark.circle" : "exclamationmark.triangle.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(PicnicColor.archive)
                .padding(.bottom, Spacing.xs)
            Text(error.title)
                .picnicDisplay(36)
                .fixedSize(horizontal: false, vertical: true)
            if let step = updater.failedStep {
                Text("Failed at: \(step.title)")
                    .font(PicnicFont.label)
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
    }

    private func fallbacks(updater: UpdateManager) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Other ways to update")
                .picnicLabel()

            VStack(spacing: 0) {
                FallbackRow(
                    icon: copiedItem == "link" ? "checkmark" : "link",
                    title: copiedItem == "link" ? "Link copied" : "Copy IPA link",
                    subtitle: "The public direct link to Picnic.ipa, no sign-in needed. Paste it into LiveContainer's install field or Safari."
                ) {
                    updater.copyIPALink()
                    markCopied("link")
                }
                Divider().overlay(PicnicColor.stroke)
                FallbackRow(
                    icon: "square.and.arrow.down",
                    title: "Install via LiveContainer",
                    subtitle: "Opens livecontainer://install with the public IPA link, which LiveContainer downloads and installs itself. LiveContainer ignores it while Picnic is running inside it; if nothing happens, copy the link instead."
                ) {
                    updater.openInstallViaLiveContainer()
                }
                Divider().overlay(PicnicColor.stroke)
                FallbackRow(
                    icon: "safari",
                    title: "Open release page in Safari",
                    subtitle: "Download Picnic.ipa from the public release and install it from LiveContainer."
                ) {
                    updater.openReleasePage()
                }
                Divider().overlay(PicnicColor.stroke)
                FallbackRow(
                    icon: "square.stack.3d.up",
                    title: "Open LiveContainer",
                    subtitle: updater.environment.status == .detected
                        ? "Closes Picnic and opens LiveContainer's app list."
                        : "Switches to LiveContainer."
                ) {
                    updater.openLiveContainer()
                }
            }
            .glassBackground(cornerRadius: Radius.md)
        }
    }

    private func markCopied(_ item: String) {
        Haptics.success()
        withPicnicAnimation(Motion.snappy) { copiedItem = item }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withPicnicAnimation(Motion.snappy) {
                if copiedItem == item { copiedItem = nil }
            }
        }
    }
}

private struct FallbackRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PicnicColor.lime)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PicnicFont.subheadline.weight(.semibold))
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text(subtitle)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The full, timestamped update log with copy and share actions.
struct UpdateLogView: View {
    @State private var copied = false

    var body: some View {
        let updater = UpdateManager.shared
        let lines = updater.log.lines

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if lines.isEmpty {
                        Text("Nothing logged yet.")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .padding(.top, Spacing.lg)
                    }
                    ForEach(lines) { line in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line.timestamp)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(PicnicColor.textTertiary)
                            Text(line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(color(for: line.level))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .onAppear {
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: lines.count) { _, _ in
                if let last = lines.last {
                    withPicnicAnimation(Motion.smooth) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .picnicBackground(animated: false)
        .navigationTitle("Update log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = updater.log.text
                        copied = true
                        Haptics.success()
                    } label: {
                        Label("Copy log", systemImage: "doc.on.doc")
                    }
                    Button {
                        updater.copyDiagnostics()
                        copied = true
                        Haptics.success()
                    } label: {
                        Label("Copy log + diagnostics", systemImage: "stethoscope")
                    }
                    ShareLink(item: UpdateDiagnostics.report(manager: updater)) {
                        Label("Share diagnostics", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: copied ? "checkmark.circle" : "ellipsis.circle")
                }
            }
        }
    }

    private func color(for level: UpdateLog.Level) -> Color {
        switch level {
        case .info: return PicnicColor.textPrimary
        case .warning: return PicnicColor.favorite
        case .error: return PicnicColor.archive
        }
    }
}
