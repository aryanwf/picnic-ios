import Accelerate
import Foundation

/// Tunable thresholds for the on-device heuristics.
enum AnalysisThresholds {
    /// Max feature-print distance (normalized vectors, 0...2) between near-duplicates.
    static let duplicateDistance: Float = 0.42
    /// Looser distance accepted when two shots are only seconds apart (bursts).
    static let burstDistance: Float = 0.55
    static let burstWindow: TimeInterval = 8
    /// Max gap between consecutive shots in one near-duplicate group.
    static let duplicateWindow: TimeInterval = 5 * 60
    /// Max face-print distance to join a person cluster.
    static let faceDistance: Float = 0.62
    /// Faces needed before a cluster becomes a Person.
    static let minFacesPerPerson = 3
    /// Laplacian variance (0...255 grayscale, ~512 px) under which a photo counts as blurry.
    static let blurryVariance: Double = 60
    /// Average luminance under which a photo counts as a dark / pocket shot.
    static let darkLuminance: Double = 0.09
    /// Grayscale standard deviation under which a frame counts as uniform.
    static let uniformContrast: Double = 7
    /// Videos at least this big are "giant".
    static let hugeVideoBytes: Int64 = 150 * 1_024 * 1_024
}

/// Best Shot ranking (spec N2): sharpness, face quality and aesthetics in one 0...1 score.
enum BestShotScoring {
    /// Maps a Laplacian variance to 0...1 on a log scale.
    static func sharpness(_ variance: Double?) -> Double {
        guard let variance, variance > 0 else { return 0.3 }
        return min(1, log(1 + variance) / log(1 + 1_500))
    }

    /// Aesthetics score -1...1 mapped to 0...1.
    static func aesthetics(_ score: Double?) -> Double? {
        guard let score else { return nil }
        return max(0, min(1, (score + 1) / 2))
    }

    static func score(blurScore: Double?, faceQuality: Double?, faceCount: Int?, aestheticScore: Double?) -> Double {
        var total = 0.0
        var weights = 0.0
        total += 0.5 * sharpness(blurScore)
        weights += 0.5
        if let faceQuality, (faceCount ?? 0) > 0 {
            total += 0.3 * max(0, min(1, faceQuality))
            weights += 0.3
        }
        if let aesthetic = aesthetics(aestheticScore) {
            total += 0.35 * aesthetic
            weights += 0.35
        }
        return weights > 0 ? total / weights : 0
    }
}

/// Pure clustering helpers (no PhotoKit or SwiftData), so they run on any thread.
enum SimilarityClustering {
    struct Item {
        let id: String
        let date: Date
        let vector: [Float]
    }

    /// Groups near-duplicates: walks the items in time order and keeps adding a shot to the current
    /// group while it is close in time and close in appearance to the previous shot (or the group's first).
    static func nearDuplicateGroups(_ items: [Item]) -> [[String]] {
        let sorted = items.sorted { $0.date < $1.date }
        var groups: [[String]] = []
        var current: [Item] = []

        func flush() {
            if current.count >= 2 { groups.append(current.map(\.id)) }
            current.removeAll(keepingCapacity: true)
        }

        for item in sorted {
            guard let previous = current.last, let first = current.first else {
                current = [item]
                continue
            }
            let gap = item.date.timeIntervalSince(previous.date)
            guard gap <= AnalysisThresholds.duplicateWindow else {
                flush()
                current = [item]
                continue
            }
            let limit = gap <= AnalysisThresholds.burstWindow ? AnalysisThresholds.burstDistance : AnalysisThresholds.duplicateDistance
            let close = FeatureVector.distance(item.vector, previous.vector) <= limit
                || FeatureVector.distance(item.vector, first.vector) <= limit
            if close {
                current.append(item)
            } else {
                flush()
                current = [item]
            }
        }
        flush()
        return groups
    }

    struct Face {
        let id: UUID
        let vector: [Float]
        let personID: UUID?
    }

    struct FaceClusteringResult {
        /// Unassigned faces that joined an existing person.
        var assignments: [UUID: UUID] = [:]
        /// New clusters of unassigned faces, big enough to become a Person.
        var newClusters: [[UUID]] = []
    }

    /// Assigns unclustered faces to the nearest existing person, then greedily clusters the rest
    /// (leader clustering on running centroids).
    static func clusterFaces(_ faces: [Face]) -> FaceClusteringResult {
        var result = FaceClusteringResult()
        var byPerson: [UUID: [[Float]]] = [:]
        for face in faces {
            if let personID = face.personID { byPerson[personID, default: []].append(face.vector) }
        }
        let centroids: [(UUID, [Float])] = byPerson.compactMap { key, vectors in
            FeatureVector.centroid(vectors).map { (key, $0) }
        }

        var leftovers: [Face] = []
        for face in faces where face.personID == nil {
            var best: (UUID, Float)?
            for (personID, centroid) in centroids {
                let distance = FeatureVector.distance(face.vector, centroid)
                if distance < (best?.1 ?? .infinity) { best = (personID, distance) }
            }
            if let best, best.1 <= AnalysisThresholds.faceDistance {
                result.assignments[face.id] = best.0
            } else {
                leftovers.append(face)
            }
        }

        var clusters: [FaceCluster] = []
        for face in leftovers {
            var bestIndex: Int?
            var bestDistance = Float.infinity
            for (index, cluster) in clusters.enumerated() {
                let distance = FeatureVector.distance(face.vector, cluster.centroid)
                if distance < bestDistance {
                    bestDistance = distance
                    bestIndex = index
                }
            }
            if let bestIndex, bestDistance <= AnalysisThresholds.faceDistance {
                clusters[bestIndex].add(face)
            } else {
                clusters.append(FaceCluster(first: face))
            }
        }
        result.newClusters = clusters
            .filter { $0.members.count >= AnalysisThresholds.minFacesPerPerson }
            .map { $0.members.map(\.id) }
        return result
    }

    private struct FaceCluster {
        var sum: [Float]
        var centroid: [Float]
        var members: [Face]

        init(first: Face) {
            sum = first.vector
            centroid = first.vector
            members = [first]
        }

        mutating func add(_ face: Face) {
            guard face.vector.count == sum.count else { return }
            members.append(face)
            sum = vDSP.add(sum, face.vector)
            centroid = FeatureVector.normalized(sum)
        }
    }
}
