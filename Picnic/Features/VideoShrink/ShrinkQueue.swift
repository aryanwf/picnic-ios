import Observation
import Photos
import SwiftData
import SwiftUI
import UIKit

/// Shrinks videos one after another through `ShrinkPipeline`, the same path as the detail screen. Used by the
/// one-tap Shrink buttons, "Shrink all biggest wins" and multi-select. A failure moves on to the next video;
/// everything is reported in `summary` at the end. Shared, so a run keeps going while you switch tabs.
@MainActor
@Observable
final class ShrinkQueue {
    static let shared = ShrinkQueue()

    enum State: Equatable {
        case waiting
        case preparing
        case downloading(Double)
        case exporting(Double)
        case saving
        case done(saved: Int64)
        case failed(String)
        case cancelled

        var isFinished: Bool {
            switch self {
            case .done, .failed, .cancelled: return true
            default: return false
            }
        }

        var isActive: Bool { !isFinished && self != .waiting }

        /// This video's share of the run, 0...1. Downloading counts as the first fifth.
        var fraction: Double {
            switch self {
            case .waiting, .preparing: return 0
            case .downloading(let value): return 0.2 * min(1, max(0, value))
            case .exporting(let value): return 0.2 + 0.75 * min(1, max(0, value))
            case .saving: return 0.95
            case .done, .failed, .cancelled: return 1
            }
        }

        var text: String {
            switch self {
            case .waiting: return "Waiting"
            case .preparing: return "Getting ready…"
            case .downloading(let value): return "Downloading from iCloud… \(Int((value * 100).rounded()))%"
            case .exporting(let value): return "Shrinking… \(Int((value * 100).rounded()))%"
            case .saving: return "Saving to Photos…"
            case .done(let saved): return "Saved \(ByteFormatter.string(saved))"
            case .failed(let message): return message
            case .cancelled: return "Not shrunk"
            }
        }
    }

    struct Job: Identifiable {
        /// A video re-encoded with a preset, or a Live Photo shrunk in one of its modes.
        enum Work {
            case video(ShrinkVideoItem, ShrinkPreset)
            case livePhoto(LivePhotoItem, LivePhotoShrinkMode)
        }

        let work: Work
        var state: State = .waiting

        init(item: ShrinkVideoItem, preset: ShrinkPreset) {
            work = .video(item, preset)
        }

        init(livePhoto: LivePhotoItem, mode: LivePhotoShrinkMode) {
            work = .livePhoto(livePhoto, mode)
        }

        var id: String {
            switch work {
            case .video(let item, _): return item.id
            case .livePhoto(let item, _): return item.id
            }
        }

        var isLivePhoto: Bool {
            if case .livePhoto = work { return true }
            return false
        }

        /// One line for the queue row: "4K · 1:23 · 512.0 MB" or "Live Photo · Still only · 12.3 MB".
        var detailText: String {
            switch work {
            case .video(let item, _):
                return "\(item.resolutionLabel) · \(item.durationText) · \(ByteFormatter.string(item.bytes))"
            case .livePhoto(let item, let mode):
                return "Live Photo · \(mode.title) · \(ByteFormatter.string(item.bytes))"
            }
        }

        var accessibilityText: String {
            switch work {
            case .video(let item, _):
                return ShrinkA11y.label(for: item)
            case .livePhoto(let item, let mode):
                return "Live Photo, \(ByteFormatter.spoken(item.bytes)), \(mode.title)"
            }
        }
    }

    /// What the summary sheet shows when a run ends.
    struct Summary: Identifiable {
        let id = UUID()
        let outcomes: [ShrinkOutcome]
        let failures: [Job]
        let cancelledCount: Int
        /// How many of `outcomes` are Live Photos, for the wording.
        var livePhotoCount = 0

        var savedBytes: Int64 { outcomes.reduce(Int64(0)) { $0 + $1.savedBytes } }
        var originalBytes: Int64 { outcomes.reduce(Int64(0)) { $0 + $1.originalBytes } }

        /// "1 video", "3 Live Photos", or "4 items" for a mixed run.
        var countText: String {
            let count = outcomes.count
            if livePhotoCount == 0 { return count == 1 ? "1 video" : "\(count) videos" }
            if livePhotoCount == count { return count == 1 ? "1 Live Photo" : "\(count) Live Photos" }
            return "\(count) items"
        }
    }

    private(set) var jobs: [Job] = []
    private(set) var isRunning = false
    private(set) var isCancelling = false
    /// Bytes saved so far in this run, ticking up as each video finishes.
    private(set) var freedBytes: Int64 = 0
    /// Set when a run ends; the summary sheet clears it.
    var summary: Summary?

    @ObservationIgnored private var handle: ShrinkHandle?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var outcomes: [ShrinkOutcome] = []
    @ObservationIgnored private var livePhotoOutcomes = 0

    private init() {}

    var currentJob: Job? { jobs.first { $0.state.isActive } }

    var finishedCount: Int { jobs.filter(\.state.isFinished).count }

    /// Overall progress of the run, 0...1.
    var overallFraction: Double {
        guard !jobs.isEmpty else { return 0 }
        return jobs.reduce(0) { $0 + $1.state.fraction } / Double(jobs.count)
    }

    /// The video's job in the current run, if it's queued or running.
    func pendingState(for id: String) -> State? {
        guard let job = jobs.first(where: { $0.id == id }), !job.state.isFinished else { return nil }
        return job.state
    }

    /// The video's result in the current or last run.
    func state(for id: String) -> State? {
        jobs.first { $0.id == id }?.state
    }

    func contains(_ id: String) -> Bool { pendingState(for: id) != nil }

    /// Queues `items` with `preset`. Starts a run, or adds to the running one.
    func enqueue(_ items: [ShrinkVideoItem], preset: ShrinkPreset, context: ModelContext) {
        enqueue(jobs: items.map { Job(item: $0, preset: preset) }, context: context)
    }

    /// Queues Live Photos with one `mode` for all of them. Starts a run, or adds to the running one.
    func enqueue(livePhotos items: [LivePhotoItem], mode: LivePhotoShrinkMode, context: ModelContext) {
        enqueue(jobs: items.map { Job(livePhoto: $0, mode: mode) }, context: context)
    }

    private func enqueue(jobs newJobs: [Job], context: ModelContext) {
        var seen = Set<String>()
        let fresh = newJobs.filter { !contains($0.id) && seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        if !isRunning {
            summary = nil
            jobs = []
            outcomes = []
            livePhotoOutcomes = 0
            freedBytes = 0
        }
        let freshIDs = Set(fresh.map(\.id))
        jobs.removeAll { freshIDs.contains($0.id) }
        jobs.append(contentsOf: fresh)
        self.context = context
        guard !isRunning else { return }
        isRunning = true
        isCancelling = false
        Task { await run() }
    }

    /// Stops the current export and skips the rest. Finished copies stay.
    func cancel() {
        guard isRunning else { return }
        isCancelling = true
        handle?.cancel()
    }

    /// Removes a waiting video from the run.
    func remove(_ id: String) {
        jobs.removeAll { $0.id == id && $0.state == .waiting }
    }

    private func run() async {
        // Exports stop when the app is suspended, so keep the screen on and ask for a little background time.
        UIApplication.shared.isIdleTimerDisabled = true
        let backgroundTask = BackgroundTask()
        backgroundTask.begin { [weak self] in
            self?.cancel()
        }
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            backgroundTask.end()
        }

        while !isCancelling, let job = jobs.first(where: { $0.state == .waiting }) {
            let id = job.id
            let handle = ShrinkHandle()
            self.handle = handle
            let result: Result<ShrinkOutcome, ShrinkFailure>
            switch job.work {
            case let .video(item, preset):
                result = await ShrinkPipeline.shrink(
                    item: item,
                    preset: preset,
                    needsDownload: ShrinkLibraryModel.shared.needsDownload(id),
                    handle: handle
                ) { [weak self] phase in
                    self?.apply(phase, to: id)
                }
            case let .livePhoto(item, mode):
                result = await LivePhotoShrinkPipeline.shrink(item: item, mode: mode, handle: handle) { [weak self] phase in
                    self?.apply(phase, to: id)
                }
            }
            self.handle = nil

            switch result {
            case .success(let outcome):
                if let context {
                    ShrinkPipeline.record(outcome, context: context)
                }
                outcomes.append(outcome)
                setState(.done(saved: outcome.savedBytes), for: id)
                withPicnicAnimation(Motion.smooth) { freedBytes += outcome.savedBytes }
                if job.isLivePhoto {
                    livePhotoOutcomes += 1
                    LivePhotoLibraryModel.shared.markShrunk(id)
                } else {
                    ShrinkLibraryModel.shared.markShrunk(id)
                }
                Haptics.impact(.light)
            case .failure(.cancelled):
                setState(.cancelled, for: id)
            case .failure(let failure):
                let fallback = job.isLivePhoto ? "Couldn't shrink this Live Photo." : "Couldn't shrink this video."
                setState(.failed(failure.errorDescription ?? fallback), for: id)
            }
        }

        for index in jobs.indices where jobs[index].state == .waiting {
            jobs[index].state = .cancelled
        }
        let failures = jobs.filter {
            if case .failed = $0.state { return true }
            return false
        }
        let cancelled = jobs.filter { $0.state == .cancelled }.count
        isRunning = false
        isCancelling = false
        context = nil
        if outcomes.isEmpty && failures.isEmpty {
            // Cancelled before anything finished: nothing to sum up.
            jobs = []
            return
        }
        if failures.isEmpty && !outcomes.isEmpty {
            Haptics.success()
        } else {
            Haptics.warning()
        }
        summary = Summary(outcomes: outcomes, failures: failures, cancelledCount: cancelled, livePhotoCount: livePhotoOutcomes)
    }

    private func apply(_ phase: ShrinkPhase, to id: String) {
        switch phase {
        case .preparing: setState(.preparing, for: id)
        case .downloading(let value): setState(.downloading(value), for: id)
        case .exporting(let value): setState(.exporting(value), for: id)
        case .saving: setState(.saving, for: id)
        }
    }

    private func setState(_ state: State, for id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state != state else { return }
        jobs[index].state = state
    }

    /// The summary's one decision: move the originals to the Archive (to delete later), or keep both.
    func archiveOriginals(of summary: Summary, context: ModelContext) {
        ShrinkPipeline.archiveOriginals(of: summary.outcomes, context: context)
        Haptics.success()
    }
}

/// A UIKit background task that's ended exactly once, from the expiration handler or when the work is done.
@MainActor
private final class BackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin(onExpire: @escaping () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Shrink videos") { [weak self] in
            onExpire()
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
