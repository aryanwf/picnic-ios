import Foundation
import Network

/// Watches the network path (`NWPathMonitor`) so Wi-Fi-only features can skip downloads on cellular.
/// Thread-safe; it starts on first use.
final class NetworkMonitor: @unchecked Sendable {
    static let shared = NetworkMonitor()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensive = false

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.setExpensive(path.isExpensive || path.isConstrained)
        }
        monitor.start(queue: DispatchQueue(label: "com.aryanwf.picnic.network-monitor", qos: .utility))
    }

    /// True on cellular, a personal hotspot or in Low Data Mode.
    var isExpensive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return expensive
    }

    private func setExpensive(_ value: Bool) {
        lock.lock()
        expensive = value
        lock.unlock()
    }
}
