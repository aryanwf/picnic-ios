import SwiftData
import SwiftUI

/// Glass card showing what the on-device analysis is doing, with pause / resume.
struct AnalysisProgressCard: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }

    var body: some View {
        GlassCard {
            HStack(alignment: .center, spacing: Spacing.md) {
                ZStack {
                    ProgressRing(progress: monitor.fraction, lineWidth: 5)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PicnicColor.lime)
                        .symbolEffect(.pulse, isActive: monitor.isWorking)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(PicnicFont.headline)
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text(smartAnalysisEnabled ? monitor.statusText : "Turn it on to find blurry shots, duplicates, documents and people.")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .contentTransition(.numericText())
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                actionButton
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard smartAnalysisEnabled else { return "Smart analysis is off" }
        if monitor.phase == .finished { return "Library analyzed" }
        if monitor.isWorking { return "Analyzing on your iPhone · \(Int((monitor.fraction * 100).rounded()))%" }
        return "On-device analysis"
    }

    private var icon: String {
        guard smartAnalysisEnabled else { return "sparkles" }
        switch monitor.phase {
        case .finished: return "checkmark"
        case .paused: return "pause.fill"
        default: return "sparkles"
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if !smartAnalysisEnabled {
            Button("Turn on") {
                Haptics.selection()
                smartAnalysisEnabled = true
            }
            .buttonStyle(.picnicChip(selected: true))
        } else if monitor.isWorking {
            Button {
                Haptics.selection()
                Task { await AnalysisEngine.shared.stop() }
            } label: {
                Image(systemName: "pause.fill")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.textPrimary, size: 40))
            .accessibilityLabel("Pause analysis")
        } else if case .paused = monitor.phase {
            Button {
                Haptics.selection()
                let container = modelContext.container
                Task { await AnalysisEngine.shared.start(container: container) }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.picnicIcon(tint: PicnicColor.lime, size: 40))
            .accessibilityLabel("Resume analysis")
        }
    }
}
