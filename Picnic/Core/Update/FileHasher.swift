import CryptoKit
import Foundation

enum FileHasher {
    /// Streams the file through SHA-256 in 1 MB chunks. Returns the byte size and the lowercase hex digest.
    static func sizeAndSHA256(of url: URL, progress: ((Double) -> Void)? = nil) throws -> (size: Int64, sha256: String) {
        let size: Int64
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        } catch {
            throw UpdateError.fileSystem("Couldn't read the downloaded IPA: \(error.localizedDescription)")
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw UpdateError.fileSystem("Couldn't open the downloaded IPA: \(error.localizedDescription)")
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        var processed: Int64 = 0
        while true {
            let chunk: Data
            do {
                chunk = try autoreleasepool { try handle.read(upToCount: 1 << 20) ?? Data() }
            } catch {
                throw UpdateError.fileSystem("Reading the IPA failed: \(error.localizedDescription)")
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            processed += Int64(chunk.count)
            if size > 0 {
                progress?(Double(processed) / Double(size))
            }
        }
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (size, hex)
    }
}

/// Forwards progress values (0...1) at most once per percent.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Double = -1
    private let sink: @Sendable (Double) -> Void

    init(_ sink: @escaping @Sendable (Double) -> Void) {
        self.sink = sink
    }

    func report(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        let shouldSend: Bool = lock.withLock {
            if clamped - last >= 0.01 || (clamped >= 1 && last < 1) {
                last = clamped
                return true
            }
            return false
        }
        if shouldSend {
            sink(clamped)
        }
    }
}
