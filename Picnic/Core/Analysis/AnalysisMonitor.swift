import Foundation
import Observation

/// Settings read by the analysis engine from any thread.
enum AnalysisSettings {
    enum Key {
        /// Face grouping for People (opt-in, off by default).
        static let peopleEnabled = "settings.peopleAnalysisEnabled"
    }

    /// `AppSettings.Key.smartAnalysisEnabled`, default on.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: AppSettings.Key.smartAnalysisEnabled) as? Bool ?? true
    }

    static var isPeopleEnabled: Bool {
        UserDefaults.standard.object(forKey: Key.peopleEnabled) as? Bool ?? false
    }
}

/// Live progress of `AnalysisEngine`, for the UI. Read `AnalysisMonitor.shared` in a view body and it updates itself.
@MainActor
@Observable
final class AnalysisMonitor {
    static let shared = AnalysisMonitor()

    enum Phase: Equatable {
        case idle
        case scanning
        case analyzing
        case grouping
        case finished
        case paused(String)
    }

    private(set) var phase: Phase = .idle
    /// Photos analyzed so far (including earlier runs).
    private(set) var processed = 0
    /// Photos in the library that can be analyzed.
    private(set) var total = 0
    /// Bumped whenever enough new results are saved that stacks, search and people should refresh.
    private(set) var dataRevision = 0
    private(set) var lastFinished: Date?

    var fraction: Double {
        guard total > 0 else { return phase == .finished ? 1 : 0 }
        return min(1, Double(processed) / Double(total))
    }

    var isWorking: Bool {
        switch phase {
        case .scanning, .analyzing, .grouping: return true
        default: return false
        }
    }

    var statusText: String {
        switch phase {
        case .idle: return "Waiting to start"
        case .scanning: return "Scanning your library…"
        case .analyzing: return "Looking at \(processed.formatted()) of \(total.formatted()) photos"
        case .grouping: return "Grouping look-alikes…"
        case .finished: return "All \(total.formatted()) photos analyzed"
        case .paused(let reason): return reason
        }
    }

    func setPhase(_ phase: Phase) {
        self.phase = phase
        if phase == .finished { lastFinished = Date() }
    }

    func setProgress(processed: Int, total: Int) {
        self.processed = processed
        self.total = total
    }

    func bumpData() {
        dataRevision &+= 1
    }
}
