import SwiftUI

/// Settings (spec §6.7). Pushed from Me, or shown as a sheet through `appState.showSettings()`.
/// TODO(settings): reminder time, re-index, widgets help, privacy page, Reset progress.
struct SettingsView: View {
    @AppStorage(AppSettings.Key.appearance) private var appearanceRaw = AppearanceMode.dark.rawValue
    @AppStorage(AppSettings.Key.hapticsEnabled) private var hapticsEnabled = true
    @AppStorage(AppSettings.Key.gentleMode) private var gentleMode = false
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true

    private var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $appearanceRaw) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Haptics", isOn: $hapticsEnabled)
                Toggle("Gentle Mode", isOn: $gentleMode)
            } footer: {
                Text("Gentle Mode calms motion and colors, and adds a \"Maybe later\" swipe.")
            }

            Section {
                Toggle("Smart analysis", isOn: $smartAnalysisEnabled)
            } footer: {
                Text("Finds blurry shots, duplicates and documents on your iPhone while it charges. Nothing is uploaded.")
            }

            Section("About") {
                LabeledContent("Version", value: versionString)
                Text("Your photos never leave your device. No ads, no tracking.")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textSecondary)
            }
        }
        .tint(PicnicColor.lime)
        .scrollContentBackground(.hidden)
        .picnicBackground(animated: false)
        .navigationTitle("Settings")
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .preferredColorScheme(.dark)
}
