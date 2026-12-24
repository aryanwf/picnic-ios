import Foundation
import Observation
import Photos
import SwiftData
import UIKit

/// One photo whose edit was kept: the new copy, and what the original's decision was before it was archived.
struct FlattenOutcome: Codable, Hashable, Sendable {
    let originalID: String
    let copyID: String
    let copyBytes: Int64
    let savedBytes: Int64
    let previousDecisionRaw: String
}

/// A run, kept on disk so its Undo still works after leaving the screen.
struct FlattenRunRecord: Codable, Hashable, Sendable {
    var id = UUID()
    var date = Date()
    var outcomes: [FlattenOutcome] = []
}

/// The last run, in `UserDefaults`.
enum FlattenRunStore {
    private static let key = "flatten.lastRun"

    static func load() -> FlattenRunRecord? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(FlattenRunRecord.self, from: data)
    }

    static func save(_ run: FlattenRunRecord?) {
        guard let run, !run.outcomes.isEmpty, let data = try? JSONEncoder().encode(run) else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// Undo for a run. It only works while the run's originals are still in the library (the Archive wasn't
/// emptied) and still archived. It never deletes: the copies go to the Archive, the originals come back.
@MainActor
enum FlattenUndo {
    /// The outcomes that can still be undone.
    static func undoable(_ run: FlattenRunRecord, context: ModelContext) -> [FlattenOutcome] {
        guard !run.outcomes.isEmpty else { return [] }
        let present = Set(existingAssets(run.outcomes.map(\.originalID)).map { $0.0 })
        return run.outcomes.filter { outcome in
            present.contains(outcome.originalID) && context.assetRecord(id: outcome.originalID)?.decision == .archived
        }
    }

    /// Undoes what it can and returns how many photos it put back.
    @discardableResult
    static func undo(_ run: FlattenRunRecord, context: ModelContext) -> Int {
        let outcomes = undoable(run, context: context)
        guard !outcomes.isEmpty else { return 0 }
        let copies = Dictionary(existingAssets(outcomes.map(\.copyID)), uniquingKeysWith: { first, _ in first })
        for outcome in outcomes {
            if let original = context.assetRecord(id: outcome.originalID) {
                let previous = Decision(rawValue: outcome.previousDecisionRaw) ?? .undecided
                original.decision = previous == .archived ? .undecided : previous
                // It was stored as the saving while archived. 0 means "unknown", so it's measured again.
                original.byteSize = 0
            }
            if let copy = copies[outcome.copyID] {
                context.setDecision(.archived, for: copy, knownByteSize: outcome.copyBytes)
            }
            if let copyRecord = context.assetRecord(id: outcome.copyID) {
                copyRecord.flattenedFromAssetID = nil
                copyRecord.flattenSavedBytes = nil
            }
        }
        try? context.save()

        let undone = Set(outcomes.map(\.originalID))
        if var stored = FlattenRunStore.load(), stored.id == run.id {
            stored.outcomes.removeAll { undone.contains($0.originalID) }
            FlattenRunStore.save(stored)
        }
        return outcomes.count
    }
}

/// The assets among `ids` that still exist, with their IDs.
private func existingAssets(_ ids: [String]) -> [(String, PHAsset)] {
    guard !ids.isEmpty else { return [] }
    var found: [(String, PHAsset)] = []
    PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
        found.append((asset.localIdentifier, asset))
    }
    return found
}

/// Runs a confirmed selection one photo at a time. Each photo is finished (copy saved and confirmed, copy
/// recorded as kept, original archived, run saved) before the next starts, so stopping or a crash never
/// leaves an original archived without its copy.
@MainActor
@Observable
final class FlattenRunModel {
    enum Stage: Equatable {
        case running
        case finished
    }

    struct Failure: Identifiable, Hashable {
        let id: String
        let message: String
    }

    let items: [EditedPhotoItem]
    private(set) var stage: Stage = .running
    private(set) var index = 0
    private(set) var phase: FlattenPhase = .preparing
    private(set) var outcomes: [FlattenOutcome] = []
    private(set) var failures: [Failure] = []
    private(set) var stopRequested = false
    private(set) var stoppedForSpace = false
    private(set) var undoneCount: Int?
    private(set) var run = FlattenRunRecord()
    @ObservationIgnored private var started = false

    init(items: [EditedPhotoItem]) {
        self.items = items
    }

    var savedBytes: Int64 { outcomes.reduce(Int64(0)) { $0 + $1.savedBytes } }

    var currentItem: EditedPhotoItem? { items.indices.contains(index) ? items[index] : nil }

    /// 0...1 over the whole run, including the current photo's download.
    var overallProgress: Double {
        guard !items.isEmpty else { return 1 }
        if stage == .finished { return 1 }
        var current = 0.0
        if case let .downloading(value) = phase { current = value * 0.8 }
        if case .saving = phase { current = 0.9 }
        return min(1, (Double(index) + current) / Double(items.count))
    }

    var skippedCount: Int { max(0, items.count - outcomes.count - failures.count) }

    func requestStop() {
        stopRequested = true
    }

    func start(context: ModelContext) async {
        guard !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        for (position, item) in items.enumerated() {
            if stopRequested { break }
            index = position
            phase = .preparing
            let result = await FlattenService.flatten(item) { [weak self] phase in
                self?.phase = phase
            }
            switch result {
            case let .success(saved):
                record(saved, for: item, context: context)
            case let .failure(failure):
                failures.append(Failure(id: item.id, message: failure.errorDescription ?? "Something went wrong."))
                if failure.stopsRun {
                    stoppedForSpace = true
                    stopRequested = true
                }
            }
        }
        index = items.count
        stage = .finished
        if outcomes.isEmpty {
            Haptics.warning()
        } else {
            Haptics.success()
        }
    }

    private func record(_ saved: FlattenSaved, for item: EditedPhotoItem, context: ModelContext) {
        guard let original = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
        let previous = context.assetRecord(id: item.id)?.decision ?? .undecided
        let saving = max(0, (item.totalBytes ?? 0) - saved.copyBytes)
        let savedBytes = item.totalBytes != nil && saved.copyBytes > 0 ? saving : item.estimatedSaving
        context.recordFlattenedCopy(copyID: saved.copyID, of: original, copyBytes: saved.copyBytes, savedBytes: savedBytes)
        // The Archive counts what emptying it frees. The edit lives on in the copy, so that's the saving, not
        // the original's whole size.
        context.setDecision(.archived, for: original, knownByteSize: savedBytes > 0 ? savedBytes : nil)
        try? context.save()

        let outcome = FlattenOutcome(
            originalID: item.id,
            copyID: saved.copyID,
            copyBytes: saved.copyBytes,
            savedBytes: savedBytes,
            previousDecisionRaw: previous.rawValue
        )
        outcomes.append(outcome)
        run.outcomes.append(outcome)
        FlattenRunStore.save(run)
    }

    /// How many photos of this run can still be put back.
    func undoableCount(context: ModelContext) -> Int {
        guard undoneCount == nil else { return 0 }
        return FlattenUndo.undoable(run, context: context).count
    }

    func undo(context: ModelContext) {
        let count = FlattenUndo.undo(run, context: context)
        undoneCount = count
        if count > 0 { Haptics.success() }
    }
}
