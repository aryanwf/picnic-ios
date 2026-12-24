import Foundation
import Observation

/// The storage breakdown for the UI: the last summary plus what the background measurer is doing. Shared by the
/// Storage screen, the Me card and the Shrink link. The work happens in `StorageMeasurer`, never on the main thread.
@MainActor
@Observable
final class StorageBreakdownModel {
    static let shared = StorageBreakdownModel()

    enum Status: Equatable {
        case idle
        case checking
        case measuring(done: Int, total: Int)
    }

    private(set) var summary: StorageSummary?
    private(set) var status: Status = .idle
    private(set) var hasLoadedCache = false

    @ObservationIgnored private var refreshedToken: Int?
    @ObservationIgnored private var refreshedLimited: Bool?

    private init() {}

    var isWorking: Bool { status != .idle }

    /// 0...1 while reading resources, nil otherwise.
    var progress: Double? {
        guard case .measuring(let done, let total) = status, total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }

    /// "Measuring… 42%", "Checking for changes…", or nil when idle.
    var statusText: String? {
        switch status {
        case .idle: return nil
        case .checking: return "Checking for changes…"
        case .measuring:
            let percent = Int(((progress ?? 0) * 100).rounded(.down))
            return "Measuring… \(percent)%"
        }
    }

    /// Shows the breakdown cached on disk, if any, without reading the library. Cheap enough for the Me tab.
    func loadCached(photos: PhotoLibraryService) async {
        guard photos.authorization.canRead, !hasLoadedCache else { return }
        hasLoadedCache = true
        let cached = await StorageMeasurer.shared.cachedSummary()
        if summary == nil {
            summary = cached
        }
    }

    /// Re-measures what changed since the last run (everything, the first time). Skipped when the library hasn't
    /// changed since this launch's last refresh, unless `force` is set.
    func refresh(photos: PhotoLibraryService, force: Bool = false) async {
        guard photos.authorization.canRead else {
            summary = nil
            status = .idle
            return
        }
        let token = photos.changeToken
        let limited = photos.authorization == .limited
        if !force, summary != nil, refreshedToken == token, refreshedLimited == limited { return }

        await loadCached(photos: photos)
        if status == .idle {
            status = .checking
        }
        let result = await StorageMeasurer.shared.refresh(isLimited: limited) { [weak self] phase in
            await self?.apply(phase)
        }
        if let result {
            summary = result
        }
        refreshedToken = token
        refreshedLimited = limited
        status = .idle
    }

    /// The assets in `category`, largest first.
    func items(in category: StorageCategory) async -> [StorageItem] {
        await StorageMeasurer.shared.items(in: category)
    }

    private func apply(_ phase: StorageMeasurer.Phase) {
        switch phase {
        case .checking:
            if case .measuring = status { return }
            status = .checking
        case .measuring(let done, let total):
            status = .measuring(done: done, total: total)
        }
    }
}
