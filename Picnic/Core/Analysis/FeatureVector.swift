import Accelerate
import Foundation
import Vision

/// Feature prints are stored as L2-normalized Float32 vectors, so the Euclidean distance between two
/// prints is in 0...2 no matter which Vision revision produced them.
enum FeatureVector {
    /// Reads a Vision feature print into a normalized vector. Returns nil for unknown element types.
    static func make(from observation: VNFeaturePrintObservation) -> [Float]? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        let data = observation.data
        var values: [Float]
        switch observation.elementType {
        case .float:
            guard data.count >= count * MemoryLayout<Float>.size else { return nil }
            values = data.withUnsafeBytes { raw -> [Float] in
                Array(raw.bindMemory(to: Float.self).prefix(count))
            }
        case .double:
            guard data.count >= count * MemoryLayout<Double>.size else { return nil }
            values = data.withUnsafeBytes { raw -> [Float] in
                raw.bindMemory(to: Double.self).prefix(count).map { Float($0) }
            }
        default:
            return nil
        }
        return normalized(values)
    }

    static func normalized(_ values: [Float]) -> [Float] {
        guard !values.isEmpty else { return values }
        var sumSquares: Float = 0
        vDSP_svesq(values, 1, &sumSquares, vDSP_Length(values.count))
        let norm = sqrt(sumSquares)
        guard norm > 0 else { return values }
        var divisor = norm
        var result = [Float](repeating: 0, count: values.count)
        vDSP_vsdiv(values, 1, &divisor, &result, 1, vDSP_Length(values.count))
        return result
    }

    static func encode(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func decode(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw -> [Float] in
            Array(raw.bindMemory(to: Float.self).prefix(count))
        }
    }

    /// Euclidean distance. Returns `.infinity` when the lengths differ.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var result: Float = 0
        vDSP_distancesq(a, 1, b, 1, &result, vDSP_Length(a.count))
        return sqrt(result)
    }

    /// Normalized mean of several vectors (cluster centroid).
    static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, !first.isEmpty else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in vectors where vector.count == first.count {
            sum = vDSP.add(sum, vector)
        }
        return normalized(sum)
    }
}
