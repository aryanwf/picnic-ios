import Foundation
import Photos
import SwiftData
import UIKit

/// Background on-device analysis (spec N1/N2/N3/N7).
///
/// Walks the photo library newest first and, for each photo, computes a Vision feature print, a blur score,
/// classification labels, fast OCR text, luminance/contrast (pocket shots), aesthetics on iOS 18 and,
/// when People is on, face crops with their own feature prints. Results go into `AssetRecord`;
/// near-duplicates become `SimilarGroup`s and face clusters become `Person`s.
///
/// - Resumable: each record stores the version it was analyzed with, so a new run only does what is missing.
/// - Throttled: pauses between photos, slows down in Low Power Mode or when the device is warm.
/// - Respects `AppSettings.Key.smartAnalysisEnabled`, checked before every photo.
/// - Progress is published on `AnalysisMonitor.shared`.
///
/// Start it with `await AnalysisEngine.shared.start(container:)`. `SmartAnalysisDriver` does this at launch.
actor AnalysisEngine {
    static let shared = AnalysisEngine()

    /// Bump to re-analyze every photo after changing the core pass.
    static let coreVersion = 1
    /// Bump to recompute faces.
    static let faceVersion = 1

    private let analyzer = ImageAnalyzer()
    private var runTask: Task<Void, Never>?
    private var generation = 0
    private var rerunRequested = false

    private let batchSize = 12
    /// Run the grouping passes after this many newly analyzed photos (plus at the end of a run).
    private let groupingInterval = 600

    /// Starts (or re-triggers) a run. Safe to call often: a running pass just schedules one more sweep.
    func start(container: ModelContainer) {
        if runTask != nil {
            rerunRequested = true
            return
        }
        generation += 1
        let current = generation
        rerunRequested = false
        runTask = Task(priority: .utility) {
            await self.runLoop(container: container, generation: current)
        }
    }

    /// Stops after the current photo. Progress so far is kept.
    func stop(reason: String = "Paused") {
        generation += 1
        runTask?.cancel()
        runTask = nil
        rerunRequested = false
        Task { @MainActor in
            AnalysisMonitor.shared.setPhase(.paused(reason))
        }
    }

    /// Drops the current pass (keeping saved results) and starts a fresh one right away,
    /// e.g. after `AnalysisWriter.resetAnalysis(in:)` for "Re-scan library".
    func restart(container: ModelContainer) {
        generation += 1
        runTask?.cancel()
        runTask = nil
        rerunRequested = false
        start(container: container)
    }

    var isRunning: Bool { runTask != nil }

    // MARK: Run loop

    private func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation && !Task.isCancelled
    }

    private func runLoop(container: ModelContainer, generation: Int) async {
        repeat {
            rerunRequested = false
            await runOnce(container: container, generation: generation)
        } while rerunRequested && isCurrent(generation)
        if generation == self.generation {
            runTask = nil
        }
    }

    private func runOnce(container: ModelContainer, generation: Int) async {
        guard AnalysisSettings.isEnabled else {
            await setPhase(.paused("Smart analysis is off"))
            return
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            await setPhase(.paused("Needs photo access"))
            return
        }

        await setPhase(.scanning)
        let peopleEnabled = AnalysisSettings.isPeopleEnabled
        let plan = makePlan(container: container, peopleEnabled: peopleEnabled)
        await publishProgress(processed: plan.imageTotal - plan.pendingImages, total: plan.imageTotal)

        if !plan.missingIDs.isEmpty {
            let missing = plan.missingIDs
            await MainActor.run {
                AnalysisWriter.prune(assetIDs: missing, in: container.mainContext)
            }
        }

        var done = plan.imageTotal - plan.pendingImages
        var sinceGrouping = 0
        var sinceBump = 0
        var batch: [AssetAnalysis] = []
        var stoppedEarly = false

        if !plan.work.isEmpty {
            await setPhase(.analyzing)
        }

        for item in plan.work {
            guard isCurrent(generation), AnalysisSettings.isEnabled else {
                stoppedEarly = true
                break
            }
            await throttle()
            guard isCurrent(generation) else {
                stoppedEarly = true
                break
            }

            let result = await analyze(item, peopleEnabled: peopleEnabled)
            batch.append(result)
            if item.asset.mediaType == .image {
                done += 1
                sinceGrouping += 1
                sinceBump += 1
            }

            if batch.count >= batchSize {
                await flush(&batch, container: container)
                await publishProgress(processed: done, total: plan.imageTotal)
                if sinceBump >= 120 {
                    sinceBump = 0
                    await bumpData()
                }
            }
            if sinceGrouping >= groupingInterval {
                await flush(&batch, container: container)
                sinceGrouping = 0
                await runGroupingPasses(container: container, peopleEnabled: peopleEnabled, generation: generation)
                await setPhase(.analyzing)
            }
        }
        await flush(&batch, container: container)
        await publishProgress(processed: done, total: plan.imageTotal)

        guard isCurrent(generation), !stoppedEarly else {
            if AnalysisSettings.isEnabled == false {
                await setPhase(.paused("Smart analysis is off"))
            }
            await bumpData()
            return
        }

        if !plan.work.isEmpty || plan.needsGrouping {
            await runGroupingPasses(container: container, peopleEnabled: peopleEnabled, generation: generation)
        }
        await setPhase(.finished)
        await bumpData()
    }

    // MARK: Planning

    private struct WorkItem {
        let asset: PHAsset
        let needsCore: Bool
        let needsFaces: Bool
        let needsSize: Bool
    }

    private struct Plan {
        var work: [WorkItem] = []
        var imageTotal = 0
        var pendingImages = 0
        var missingIDs: [String] = []
        /// True when nothing is pending but groups were never built (first launch after an update).
        var needsGrouping = false
    }

    private struct RecordState {
        let analyzedVersion: Int
        let faceVersion: Int
        let hasSize: Bool
        let decided: Bool
    }

    private func makePlan(container: ModelContainer, peopleEnabled: Bool) -> Plan {
        let context = ModelContext(container)
        var states: [String: RecordState] = [:]
        let records = (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []
        for record in records {
            states[record.assetID] = RecordState(
                analyzedVersion: record.analyzedVersion,
                faceVersion: record.faceAnalyzedVersion ?? 0,
                hasSize: record.byteSize > 0,
                decided: record.decisionRaw != Decision.undecided.rawValue
            )
        }

        var plan = Plan()
        var seen = Set<String>()
        let options = PhotoLibraryService.makeOptions(mediaTypes: [.image, .video], ascending: false)
        let assets = PHAsset.fetchAssets(with: options)
        var images: [WorkItem] = []
        var videos: [WorkItem] = []
        assets.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            seen.insert(id)
            let state = states[id]
            let isImage = asset.mediaType == .image
            if isImage { plan.imageTotal += 1 }
            let needsCore = (state?.analyzedVersion ?? 0) < Self.coreVersion
            let needsFaces = isImage && peopleEnabled && (state?.faceVersion ?? 0) < Self.faceVersion
            let needsSize = !(state?.hasSize ?? false)
            guard needsCore || needsFaces || needsSize else { return }
            let item = WorkItem(asset: asset, needsCore: isImage && needsCore, needsFaces: needsFaces, needsSize: needsSize)
            if isImage {
                plan.pendingImages += 1
                images.append(item)
            } else {
                videos.append(item)
            }
        }
        // Videos only need their size, which is quick, so do them first: Giant videos fills in fast.
        plan.work = videos + images
        plan.missingIDs = states.compactMap { id, state in
            !seen.contains(id) && !state.decided ? id : nil
        }

        let groupCount = (try? context.fetchCount(FetchDescriptor<SimilarGroup>())) ?? 0
        plan.needsGrouping = groupCount == 0 && plan.imageTotal > 1
        return plan
    }

    // MARK: Per asset

    private func analyze(_ item: WorkItem, peopleEnabled: Bool) async -> AssetAnalysis {
        var result = AssetAnalysis(asset: item.asset)
        if item.needsSize || item.asset.mediaType != .image {
            result.byteSize = PhotoLibraryService.byteSize(of: item.asset)
        }
        guard item.asset.mediaType == .image, item.needsCore || item.needsFaces else { return result }

        guard let thumbnail = await analyzer.loadImage(item.asset, side: ImageAnalyzer.thumbnailSide) else {
            // Not available locally (iCloud only). Mark it done so we don't retry forever.
            result.unavailable = true
            result.ranFaces = item.needsFaces
            return result
        }

        let faces = analyzer.analyzeCore(thumbnail, into: &result, detectFaces: item.needsFaces)

        let wantsDetailOCR = result.isDocument
        let wantsFaceCrops = item.needsFaces && !faces.isEmpty
        var detail: CGImage?
        if wantsDetailOCR || wantsFaceCrops {
            detail = await analyzer.loadImage(item.asset, side: ImageAnalyzer.detailSide)
        }
        if wantsDetailOCR, let detail, let text = analyzer.recognizeText(detail) {
            result.ocrText = text
        }
        if item.needsFaces {
            result.faces = analyzer.analyzeFaces(faces, thumbnail: thumbnail, detailImage: detail)
            result.ranFaces = true
        }
        if !item.needsCore {
            // Only faces were missing; keep the stored core results.
            result.ranCore = false
        }
        return result
    }

    private func throttle() async {
        let info = ProcessInfo.processInfo
        var delay: UInt64 = 25_000_000
        switch info.thermalState {
        case .critical:
            delay = 8_000_000_000
        case .serious:
            delay = 1_000_000_000
        case .fair:
            delay = 120_000_000
        default:
            break
        }
        if info.isLowPowerModeEnabled {
            delay = max(delay, 400_000_000)
        }
        try? await Task.sleep(nanoseconds: delay)
    }

    private func flush(_ batch: inout [AssetAnalysis], container: ModelContainer) async {
        guard !batch.isEmpty else { return }
        let results = batch
        batch.removeAll(keepingCapacity: true)
        let core = Self.coreVersion
        let face = Self.faceVersion
        await MainActor.run {
            AnalysisWriter.apply(results, coreVersion: core, faceVersion: face, in: container.mainContext)
        }
    }

    // MARK: Grouping passes

    private func runGroupingPasses(container: ModelContainer, peopleEnabled: Bool, generation: Int) async {
        guard isCurrent(generation) else { return }
        await setPhase(.grouping)
        let groups = computeDuplicateGroups(container: container)
        await MainActor.run {
            AnalysisWriter.applyDuplicateGroups(groups, in: container.mainContext)
        }
        if peopleEnabled, isCurrent(generation) {
            let clustering = computeFaceClusters(container: container)
            await MainActor.run {
                AnalysisWriter.applyFaceClusters(clustering, in: container.mainContext)
            }
        }
        await bumpData()
    }

    private func computeDuplicateGroups(container: ModelContainer) -> [AnalysisWriter.DuplicateGroupInput] {
        let context = ModelContext(container)
        let image = PHAssetMediaType.image.rawValue
        let descriptor = FetchDescriptor<AssetRecord>(predicate: #Predicate<AssetRecord> { $0.mediaType == image })
        let records = (try? context.fetch(descriptor)) ?? []
        let screenshotBit = Int(PHAssetMediaSubtype.photoScreenshot.rawValue)
        let archived = Decision.archived.rawValue

        var items: [SimilarityClustering.Item] = []
        var scores: [String: Double] = [:]
        for record in records {
            guard record.decisionRaw != archived,
                  record.subtypes & screenshotBit == 0,
                  record.similarGroup?.resolved != true,
                  let date = record.creationDate,
                  let data = record.featurePrint else { continue }
            let vector = FeatureVector.decode(data)
            guard !vector.isEmpty else { continue }
            items.append(SimilarityClustering.Item(id: record.assetID, date: date, vector: vector))
            scores[record.assetID] = BestShotScoring.score(
                blurScore: record.blurScore,
                faceQuality: record.faceQuality,
                faceCount: record.faceCount,
                aestheticScore: record.aestheticScore
            )
        }
        return SimilarityClustering.nearDuplicateGroups(items).map { ids in
            let best = ids.max { (scores[$0] ?? 0) < (scores[$1] ?? 0) }
            return AnalysisWriter.DuplicateGroupInput(memberIDs: ids, bestID: best)
        }
    }

    private func computeFaceClusters(container: ModelContainer) -> SimilarityClustering.FaceClusteringResult {
        let context = ModelContext(container)
        let records = (try? context.fetch(FetchDescriptor<FaceObservationRecord>())) ?? []
        let faces: [SimilarityClustering.Face] = records.compactMap { record in
            let vector = FeatureVector.decode(record.featurePrint)
            guard !vector.isEmpty else { return nil }
            return SimilarityClustering.Face(id: record.id, vector: vector, personID: record.person?.id)
        }
        return SimilarityClustering.clusterFaces(faces)
    }

    // MARK: Monitor

    private func setPhase(_ phase: AnalysisMonitor.Phase) async {
        await MainActor.run {
            AnalysisMonitor.shared.setPhase(phase)
        }
    }

    private func publishProgress(processed: Int, total: Int) async {
        await MainActor.run {
            AnalysisMonitor.shared.setProgress(processed: processed, total: total)
        }
    }

    private func bumpData() async {
        await MainActor.run {
            AnalysisMonitor.shared.bumpData()
        }
    }
}
