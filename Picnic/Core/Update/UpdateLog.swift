import Foundation
import Observation

/// In-memory, timestamped log of everything the updater does. Safe to call from any thread.
/// The lines themselves sit behind a lock; `revision` is bumped on the main actor so SwiftUI redraws.
@Observable
final class UpdateLog: @unchecked Sendable {
    enum Level: String {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    struct Line: Identifiable, Hashable {
        let id: Int
        let date: Date
        let level: Level
        let text: String

        var timestamp: String { UpdateLog.timeFormatter.string(from: date) }
        var formatted: String { "\(timestamp) [\(level.rawValue)] \(text)" }
    }

    static let shared = UpdateLog()

    private let lock = NSLock()
    private let maxLines = 2_000
    @ObservationIgnored private var storage: [Line] = []
    @ObservationIgnored private var nextID = 0
    private(set) var revision = 0

    var lines: [Line] {
        _ = revision
        return lock.withLock { storage }
    }

    var text: String {
        lines.map(\.formatted).joined(separator: "\n")
    }

    func add(_ text: String, level: Level = .info) {
        let now = Date()
        lock.withLock {
            storage.append(Line(id: nextID, date: now, level: level, text: text))
            nextID += 1
            if storage.count > maxLines {
                storage.removeFirst(storage.count - maxLines)
            }
        }
        Task { @MainActor [weak self] in
            self?.revision += 1
        }
    }

    func warn(_ text: String) { add(text, level: .warning) }
    func error(_ text: String) { add(text, level: .error) }

    func clear() {
        lock.withLock { storage.removeAll() }
        Task { @MainActor [weak self] in
            self?.revision += 1
        }
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
}
