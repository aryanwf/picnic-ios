import Foundation
import SwiftData

/// Writes analysis results into the main `ModelContext`. Everything is saved on the main actor so the
/// UI's `@Query`s update right away and nothing conflicts with the swiper's decisions.
@MainActor
enum AnalysisWriter {
    static func apply(_ results: [AssetAnalysis], coreVersion: Int, faceVersion: Int, in context: ModelContext) {
        for result in results {
            let record = context.assetRecord(id: result.assetID) ?? insertRecord(for: result, in: context)
            if result.byteSize > 0 { record.byteSize = result.byteSize }

            if result.ranCore {
                record.blurScore = result.blurScore
                record.luminance = result.luminance
                record.contrast = result.contrast
                record.aestheticScore = result.aestheticScore
                record.isUtility = result.isUtility
                record.labels = result.labels
                record.labelConfidences = result.labelConfidences
                record.ocrText = result.ocrText
                record.isDocument = result.isDocument
                record.featurePrint = result.featurePrint.map { FeatureVector.encode($0) }
            }
            if result.ranCore || result.unavailable || result.mediaType != 1 {
                record.analyzedVersion = coreVersion
            }

            if result.ranFaces {
                for face in record.faces {
                    context.delete(face)
                }
                var faces: [FaceObservationRecord] = []
                for face in result.faces {
                    guard let vector = face.vector else { continue }
                    let box = face.boundingBox
                    let item = FaceObservationRecord(
                        boundingBox: [Double(box.minX), Double(box.minY), Double(box.width), Double(box.height)],
                        featurePrint: FeatureVector.encode(vector)
                    )
                    item.quality = face.quality
                    context.insert(item)
                    item.asset = record
                    faces.append(item)
                }
                record.faces = faces
                record.faceCount = result.faces.count
                record.faceQuality = result.faces.compactMap(\.quality).max()
                record.faceAnalyzedVersion = faceVersion
            }
        }
        save(context)
    }

    private static func insertRecord(for result: AssetAnalysis, in context: ModelContext) -> AssetRecord {
        let record = AssetRecord(
            assetID: result.assetID,
            creationDate: result.creationDate,
            mediaType: result.mediaType,
            subtypes: result.subtypes,
            byteSize: result.byteSize,
            latitude: result.latitude,
            longitude: result.longitude,
            isFavorite: result.isFavorite
        )
        context.insert(record)
        return record
    }

    /// Deletes undecided records whose photos left the library (decided ones belong to the archive flow).
    static func prune(assetIDs: [String], in context: ModelContext) {
        guard !assetIDs.isEmpty else { return }
        for id in assetIDs {
            if let record = context.assetRecord(id: id), record.decision == .undecided {
                context.delete(record)
            }
        }
        save(context)
    }

    /// A near-duplicate group computed by the engine.
    struct DuplicateGroupInput {
        let memberIDs: [String]
        let bestID: String?
    }

    /// Reconciles unresolved groups with the new ones: a new group reuses the existing group it overlaps most,
    /// so open screens keep pointing at a live group. Resolved groups are never touched.
    static func applyDuplicateGroups(_ groups: [DuplicateGroupInput], in context: ModelContext) {
        let existing = ((try? context.fetch(FetchDescriptor<SimilarGroup>(predicate: #Predicate<SimilarGroup> { $0.resolved == false }))) ?? [])
        var memberSets: [UUID: Set<String>] = [:]
        for group in existing {
            memberSets[group.id] = Set(group.members.map(\.assetID))
        }
        var claimed = Set<UUID>()
        var keptMembership: [String: UUID] = [:]

        for input in groups {
            let wanted = Set(input.memberIDs)
            var bestGroup: SimilarGroup?
            var bestOverlap = 0
            for group in existing where !claimed.contains(group.id) {
                let overlap = memberSets[group.id]?.intersection(wanted).count ?? 0
                if overlap > bestOverlap {
                    bestOverlap = overlap
                    bestGroup = group
                }
            }
            let group: SimilarGroup
            if let bestGroup {
                group = bestGroup
            } else {
                group = SimilarGroup()
                group.createdAt = Date()
                context.insert(group)
            }
            claimed.insert(group.id)
            group.bestAssetID = input.bestID
            for id in input.memberIDs {
                keptMembership[id] = group.id
                if let record = context.assetRecord(id: id), record.similarGroup?.id != group.id {
                    record.similarGroup = group
                }
            }
        }

        for group in existing {
            if claimed.contains(group.id) {
                for member in group.members where keptMembership[member.assetID] != group.id {
                    member.similarGroup = nil
                }
            } else {
                context.delete(group)
            }
        }
        save(context)
    }

    /// Applies face clustering: assignments to existing people plus brand-new people.
    static func applyFaceClusters(_ clustering: SimilarityClustering.FaceClusteringResult, in context: ModelContext) {
        let faces = (try? context.fetch(FetchDescriptor<FaceObservationRecord>())) ?? []
        var facesByID: [UUID: FaceObservationRecord] = [:]
        for face in faces { facesByID[face.id] = face }
        let people = (try? context.fetch(FetchDescriptor<Person>())) ?? []
        var peopleByID: [UUID: Person] = [:]
        for person in people { peopleByID[person.id] = person }

        for (faceID, personID) in clustering.assignments {
            guard let face = facesByID[faceID], let person = peopleByID[personID] else { continue }
            face.person = person
        }

        for cluster in clustering.newClusters {
            let members = cluster.compactMap { facesByID[$0] }
            guard members.count >= AnalysisThresholds.minFacesPerPerson else { continue }
            let person = Person()
            context.insert(person)
            for face in members { face.person = person }
            person.coverFaceID = members.max { ($0.quality ?? 0) < ($1.quality ?? 0) }?.id
        }

        // Drop empty unnamed people (their photos were deleted) and fix stale covers.
        for person in people {
            if person.faces.isEmpty {
                if person.name == nil { context.delete(person) }
            } else if let cover = person.coverFaceID, !person.faces.contains(where: { $0.id == cover }) {
                person.coverFaceID = person.faces.max { ($0.quality ?? 0) < ($1.quality ?? 0) }?.id
            }
        }
        save(context)
    }

    /// Marks every record as not yet analyzed so the next run redoes the whole library ("Re-scan library").
    /// Existing results stay visible until they are replaced.
    static func resetAnalysis(in context: ModelContext) {
        let records = (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []
        for record in records {
            if record.analyzedVersion != 0 { record.analyzedVersion = 0 }
            if record.faceAnalyzedVersion != nil { record.faceAnalyzedVersion = nil }
        }
        save(context)
    }

    /// Deletes every face and person (named ones too) so no face data is left on the device.
    static func forgetFaces(in context: ModelContext) {
        for face in (try? context.fetch(FetchDescriptor<FaceObservationRecord>())) ?? [] {
            context.delete(face)
        }
        for person in (try? context.fetch(FetchDescriptor<Person>())) ?? [] {
            context.delete(person)
        }
        let records = (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []
        for record in records where record.faceAnalyzedVersion != nil {
            record.faceAnalyzedVersion = nil
        }
        save(context)
    }

    /// True when any face data is stored.
    static func hasFaceData(in context: ModelContext) -> Bool {
        ((try? context.fetchCount(FetchDescriptor<FaceObservationRecord>())) ?? 0) > 0
    }

    static func save(_ context: ModelContext) {
        guard context.hasChanges else { return }
        do {
            try context.save()
        } catch {
            print("AnalysisWriter: save failed (\(error))")
        }
    }
}
