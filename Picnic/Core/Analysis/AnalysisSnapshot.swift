import Foundation
import Photos
import SwiftData

/// A read-only, thread-safe copy of one `AssetRecord`'s analysis, for building stacks and search off the main thread.
struct AnalyzedAsset: Identifiable {
    let id: String
    let date: Date?
    let mediaType: Int
    let subtypes: Int
    let byteSize: Int64
    let decision: Decision
    let isAnalyzed: Bool
    let blurScore: Double?
    let luminance: Double?
    let contrast: Double?
    let isDocument: Bool
    let isUtility: Bool?
    let aestheticScore: Double?
    let faceCount: Int
    let labels: [String]
    let confidences: [Double]
    /// Lowercased OCR text.
    let text: String?
    let groupID: UUID?
    let groupResolved: Bool

    var isImage: Bool { mediaType == PHAssetMediaType.image.rawValue }
    var isVideo: Bool { mediaType == PHAssetMediaType.video.rawValue }
    var isScreenshot: Bool { subtypes & Int(PHAssetMediaSubtype.photoScreenshot.rawValue) != 0 }
    /// Undecided or "maybe later": still a cleanup candidate.
    var isOpen: Bool { decision == .undecided || decision == .later }

    var isBlurry: Bool {
        guard isImage, !isScreenshot, let blurScore else { return false }
        return blurScore < AnalysisThresholds.blurryVariance && !isDark
    }

    var isDark: Bool {
        guard isImage, !isScreenshot else { return false }
        if let luminance, luminance < AnalysisThresholds.darkLuminance { return true }
        if let contrast, contrast < AnalysisThresholds.uniformContrast { return true }
        return false
    }

    func confidence(forLabel label: String) -> Double {
        guard let index = labels.firstIndex(of: label), index < confidences.count else { return 0 }
        return confidences[index]
    }
}

enum AnalysisSnapshot {
    /// Loads every record in a background context.
    static func load(container: ModelContainer) async -> [AnalyzedAsset] {
        await Task.detached(priority: .userInitiated) {
            loadSync(container: container)
        }.value
    }

    static func loadSync(container: ModelContainer) -> [AnalyzedAsset] {
        let context = ModelContext(container)
        let records = (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []
        return records.map { record in
            AnalyzedAsset(
                id: record.assetID,
                date: record.creationDate,
                mediaType: record.mediaType,
                subtypes: record.subtypes,
                byteSize: record.byteSize,
                decision: record.decision,
                isAnalyzed: record.analyzedVersion > 0,
                blurScore: record.blurScore,
                luminance: record.luminance,
                contrast: record.contrast,
                isDocument: record.isDocument ?? false,
                isUtility: record.isUtility,
                aestheticScore: record.aestheticScore,
                faceCount: record.faceCount ?? 0,
                labels: record.labels,
                confidences: record.labelConfidences ?? [],
                text: record.ocrText?.lowercased(),
                groupID: record.similarGroup?.id,
                groupResolved: record.similarGroup?.resolved ?? false
            )
        }
    }
}
