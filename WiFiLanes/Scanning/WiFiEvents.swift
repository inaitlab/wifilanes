import CoreWLAN
import Foundation
import os

/// Wi-Fi state changes worth an early rescan: power on/off, joining or leaving a network,
/// roaming to another access point, or a new regulatory country.
protocol WiFiEventSource: Sendable {
    func events() -> AsyncStream<Void>
}

/// CoreWLAN event monitoring. Uses its own `CWWiFiClient` so the scanner's client is untouched.
/// Without these events, turning Wi-Fi on would go unnoticed until the next timed scan.
final class WiFiEventMonitor: NSObject, WiFiEventSource, CWEventDelegate, @unchecked Sendable {
    private let client = CWWiFiClient()
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var started = false
    private let log = Logger(subsystem: "io.github.inaitlab.wifilanes", category: "events")

    private static let types: [CWEventType] = [.powerDidChange, .linkDidChange, .ssidDidChange, .bssidDidChange, .countryCodeDidChange]

    func events() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        lock.withLock {
            continuations[id] = continuation
            startIfNeeded()
        }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    /// Called with `lock` held.
    private func startIfNeeded() {
        guard !started else { return }
        started = true
        client.delegate = self
        for type in Self.types {
            do { try client.startMonitoringEvent(with: type) } catch {
                log.error("Can't monitor Wi-Fi event \(type.rawValue): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func fire(_ what: String) {
        log.info("Wi-Fi event: \(what, privacy: .public)")
        lock.withLock { continuations.values.forEach { $0.yield() } }
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { fire("power") }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) { fire("link") }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { fire("ssid") }
    func bssidDidChangeForWiFiInterface(withName interfaceName: String) { fire("bssid") }
    func countryCodeDidChangeForWiFiInterface(withName interfaceName: String) { fire("country") }
}
