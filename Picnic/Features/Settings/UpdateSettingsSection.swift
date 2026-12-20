import SwiftUI
import UIKit

/// Settings › Updates: version, last check, "Check for updates", the GitHub token (Keychain), auto-check,
/// LiveContainer status and the update log. Rendered at the top of the Settings `Form`.
struct UpdateSettingsSection: View {
    @State private var tokenDraft = ""
    @State private var isEditingToken = false
    @State private var isTesting = false
    @State private var tokenMessage: String?
    @State private var tokenMessageIsError = false
    @State private var isUpdateSheetPresented = false
    @FocusState private var tokenFieldFocused: Bool

    var body: some View {
        let updater = UpdateManager.shared

        Section {
            if !updater.hasToken {
                connectPrompt
            }

            LabeledContent("Current version", value: LocalVersion.display)
            LabeledContent("Last checked", value: updater.lastCheckText)
            statusRow(updater)

            if updater.isUpdateAvailable, let manifest = updater.manifest {
                Button {
                    Haptics.selection()
                    isUpdateSheetPresented = true
                } label: {
                    HStack {
                        Label("Update to \(manifest.displayVersion)", systemImage: "arrow.down.circle.fill")
                            .foregroundStyle(PicnicColor.lime)
                        Spacer()
                        Text(manifest.sizeText)
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.textSecondary)
                    }
                }
            } else if updater.installState == .installed {
                Button {
                    isUpdateSheetPresented = true
                } label: {
                    Label("Installed – restart LiveContainer to finish", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(PicnicColor.lime)
                }
            }

            Button {
                Task { await updater.checkForUpdates(userInitiated: true) }
            } label: {
                HStack {
                    Text("Check for updates")
                    Spacer()
                    if updater.isChecking {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(updater.isChecking || !updater.hasToken || updater.installState.isRunning)

            Toggle("Check automatically", isOn: Binding(
                get: { updater.autoCheckEnabled },
                set: { updater.setAutoCheck($0) }
            ))
        } header: {
            Text("Updates")
        } footer: {
            Text("Picnic checks the private \(UpdateConfig.repoSlug) release at launch, at most every \(Int(UpdateConfig.autoCheckInterval / 3600)) hours.")
        }
        .sheet(isPresented: $isUpdateSheetPresented, onDismiss: { updater.sheetDidDismiss() }) {
            UpdateSheet()
        }

        Section {
            tokenRows(updater)
        } header: {
            Text("GitHub access")
        } footer: {
            Text("Use a fine-grained personal access token with read-only Contents access to \(UpdateConfig.repoSlug) only. It's stored in the Keychain on this iPhone and only sent to api.github.com.")
        }

        Section {
            LabeledContent("LiveContainer") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(environmentColor(updater.environment.status))
                        .frame(width: 8, height: 8)
                    Text(updater.environment.status.title)
                }
            }
            if updater.environment.status != .notDetected {
                LabeledContent("App folder", value: updater.environment.location == .sharedApps ? "Shared" : (updater.environment.location == .privateApps ? "Private" : "Unknown"))
            }
            NavigationLink {
                UpdateLogView()
            } label: {
                Label("View update log", systemImage: "list.bullet.rectangle")
            }
        } footer: {
            Text(environmentFooter(updater.environment.status))
        }
    }

    // MARK: Rows

    private var connectPrompt: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("Connect GitHub", systemImage: "person.badge.key.fill")
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.lime)
            Text("Picnic's builds live in a private repo. Add a read-only token to get updates in the app.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
            HStack(spacing: Spacing.sm) {
                Button("Add token") {
                    isEditingToken = true
                    tokenFieldFocused = true
                }
                .buttonStyle(.picnicPrimary(fullWidth: false))
                if let url = UpdateConfig.tokenCreationURL {
                    Link("Create one", destination: url)
                        .font(PicnicFont.subheadline.weight(.semibold))
                        .foregroundStyle(PicnicColor.textPrimary)
                        .buttonStyle(.borderless)
                }
            }
            .padding(.top, Spacing.xxs)
        }
        .padding(.vertical, Spacing.xs)
    }

    @ViewBuilder
    private func statusRow(_ updater: UpdateManager) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: statusIcon(updater.checkStatus))
                .foregroundStyle(statusColor(updater.checkStatus))
            VStack(alignment: .leading, spacing: 2) {
                Text(updater.statusText)
                if case .failed(let error) = updater.checkStatus {
                    Text(error.message)
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func tokenRows(_ updater: UpdateManager) -> some View {
        if updater.hasToken && !isEditingToken {
            LabeledContent("Token", value: updater.maskedToken ?? "Saved")
            Button {
                Task { await runTest(updater) }
            } label: {
                HStack {
                    Text("Test connection")
                    Spacer()
                    if isTesting { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isTesting)
            Button("Replace token") {
                tokenDraft = ""
                tokenMessage = nil
                isEditingToken = true
                tokenFieldFocused = true
            }
            Button("Remove token", role: .destructive) {
                updater.clearToken()
                tokenMessage = nil
                Haptics.warning()
            }
        } else {
            SecureField("github_pat_…", text: $tokenDraft)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($tokenFieldFocused)
                .submitLabel(.done)
                .onSubmit { Task { await saveAndTest(updater) } }
            Button {
                Task { await saveAndTest(updater) }
            } label: {
                HStack {
                    Text("Save and test")
                    Spacer()
                    if isTesting { ProgressView().controlSize(.small) }
                }
            }
            .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)
            if UIPasteboard.general.hasStrings {
                Button("Paste from clipboard") {
                    if let value = UIPasteboard.general.string {
                        tokenDraft = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            if updater.hasToken {
                Button("Cancel") {
                    isEditingToken = false
                    tokenDraft = ""
                    tokenFieldFocused = false
                }
            }
        }
        if let tokenMessage {
            Label(tokenMessage, systemImage: tokenMessageIsError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .font(PicnicFont.footnote)
                .foregroundStyle(tokenMessageIsError ? PicnicColor.archive : PicnicColor.lime)
        }
    }

    // MARK: Actions

    private func saveAndTest(_ updater: UpdateManager) async {
        let draft = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty else { return }
        if let error = updater.saveToken(draft) {
            tokenMessage = error
            tokenMessageIsError = true
            Haptics.error()
            return
        }
        tokenDraft = ""
        isEditingToken = false
        tokenFieldFocused = false
        await runTest(updater)
    }

    private func runTest(_ updater: UpdateManager) async {
        isTesting = true
        let (ok, message) = await updater.testConnection()
        isTesting = false
        tokenMessage = message
        tokenMessageIsError = !ok
        if ok { Haptics.success() } else { Haptics.error() }
    }

    // MARK: Styling

    private func statusIcon(_ status: UpdateCheckStatus) -> String {
        switch status {
        case .idle: return "clock"
        case .checking: return "arrow.triangle.2.circlepath"
        case .needsToken: return "person.badge.key"
        case .upToDate: return "checkmark.circle.fill"
        case .available: return "arrow.down.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func statusColor(_ status: UpdateCheckStatus) -> Color {
        switch status {
        case .upToDate, .available: return PicnicColor.lime
        case .failed: return PicnicColor.archive
        default: return PicnicColor.textSecondary
        }
    }

    private func environmentColor(_ status: LiveContainerStatus) -> Color {
        switch status {
        case .detected: return PicnicColor.keep
        case .multitask: return PicnicColor.favorite
        case .notDetected: return PicnicColor.archive
        }
    }

    private func environmentFooter(_ status: LiveContainerStatus) -> String {
        switch status {
        case .detected:
            return "Updates install in place. LiveContainer re-signs Picnic the next time you open it from its app list."
        case .multitask:
            return "Picnic is in a multitask window. Open it full screen from LiveContainer to install updates."
        case .notDetected:
            return "Picnic isn't running inside LiveContainer, so updates can only be downloaded, not installed in place."
        }
    }
}
