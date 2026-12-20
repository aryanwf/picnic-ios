import SwiftData
import SwiftUI

/// Starts and stops `AnalysisEngine` from the app shell: at launch, when the app becomes active,
/// when the library changes, and when the Smart analysis or People toggles change.
/// Attach it once near the root: `.smartAnalysisDriver()`.
struct SmartAnalysisDriver: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(PhotoLibraryService.self) private var photos
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true
    @AppStorage(AnalysisSettings.Key.peopleEnabled) private var peopleEnabled = false
    @AppStorage(AppSettings.Key.hasCompletedOnboarding) private var hasCompletedOnboarding = false

    func body(content: Content) -> some View {
        content
            .onChange(of: smartAnalysisEnabled) { sync() }
            .onChange(of: peopleEnabled) { sync(restart: true) }
            .onChange(of: hasCompletedOnboarding) { sync() }
            .onChange(of: photos.authorization) { sync() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { sync() }
            }
            .task(id: photos.changeToken) {
                if photos.changeToken != 0 {
                    // Let bursts of library changes settle before sweeping again.
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if Task.isCancelled { return }
                }
                sync()
            }
    }

    private func sync(restart: Bool = false) {
        let container = modelContext.container
        let shouldRun = smartAnalysisEnabled && hasCompletedOnboarding && photos.authorization.canRead
        Task {
            let engine = AnalysisEngine.shared
            if shouldRun {
                if restart { await engine.stop() }
                await engine.start(container: container)
            } else {
                await engine.stop(reason: smartAnalysisEnabled ? "Waiting for photo access" : "Smart analysis is off")
            }
        }
    }
}

extension View {
    /// Runs the on-device analysis engine while the app is in use. Attach it once at the root.
    func smartAnalysisDriver() -> some View {
        modifier(SmartAnalysisDriver())
    }
}
