import SwiftData
import SwiftUI

/// Settings › Smart analysis: the analysis and People toggles, live progress from `AnalysisMonitor`,
/// "Re-scan library" and deleting face data.
struct AnalysisSettingsSection: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true
    @AppStorage(AnalysisSettings.Key.peopleEnabled) private var peopleEnabled = false

    @State private var confirmRescan = false
    @State private var confirmForgetFaces = false
    @State private var hasFaceData = false
    @State private var message: String?

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }

    var body: some View {
        Section {
            Toggle("Smart analysis", isOn: $smartAnalysisEnabled)
            Toggle("People", isOn: $peopleEnabled)
                .disabled(!smartAnalysisEnabled)

            if smartAnalysisEnabled {
                progressRow
            }

            Button {
                confirmRescan = true
            } label: {
                Label("Re-scan library", systemImage: "arrow.clockwise")
            }
            .disabled(!smartAnalysisEnabled)
            .confirmationDialog("Re-scan your library?", isPresented: $confirmRescan, titleVisibility: .visible) {
                Button("Re-scan library") { rescan() }
            } message: {
                Text("Picnic looks at every photo again. Your stacks stay visible while it works, and nothing is uploaded.")
            }

            if !peopleEnabled && hasFaceData {
                Button("Delete face data", role: .destructive) {
                    confirmForgetFaces = true
                }
                .confirmationDialog("Delete face data?", isPresented: $confirmForgetFaces, titleVisibility: .visible) {
                    Button("Delete face data", role: .destructive) { forgetFaces() }
                } message: {
                    Text("Removes every face Picnic found and the names you gave people. Your photos are not touched.")
                }
            }
        } header: {
            Text("Smart analysis")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Finds blurry shots, duplicates and documents on your iPhone while Picnic is open, and picks up where it left off next time. Nothing is uploaded.")
                Text("People groups faces that look alike so you can sort photos of someone. Face data is made and kept only on this iPhone, never shared or used for anything else. Off by default.")
                if let message {
                    Text(message)
                }
            }
        }
        .task(id: peopleEnabled) {
            hasFaceData = AnalysisWriter.hasFaceData(in: modelContext)
        }
    }

    private var progressRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Progress")
                Spacer()
                if monitor.isWorking {
                    ProgressView().controlSize(.small)
                }
                Text("\(Int((monitor.fraction * 100).rounded()))%")
                    .font(PicnicFont.number(15))
                    .foregroundStyle(PicnicColor.textSecondary)
                    .contentTransition(.numericText())
            }
            ProgressView(value: monitor.fraction)
                .tint(PicnicColor.lime)
            Text(monitor.statusText)
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
                .contentTransition(.numericText())
            if let finished = monitor.lastFinished, !monitor.isWorking {
                Text("Last finished \(finished.formatted(.relative(presentation: .named)))")
                    .font(PicnicFont.caption)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    @MainActor
    private func rescan() {
        let container = modelContext.container
        AnalysisWriter.resetAnalysis(in: modelContext)
        Haptics.success()
        message = "Re-scan started."
        Task {
            await AnalysisEngine.shared.restart(container: container)
        }
    }

    @MainActor
    private func forgetFaces() {
        AnalysisWriter.forgetFaces(in: modelContext)
        hasFaceData = false
        AnalysisMonitor.shared.bumpData()
        Haptics.success()
        message = "Face data deleted."
    }
}
