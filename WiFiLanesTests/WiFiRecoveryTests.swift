import XCTest
@testable import WiFiLanes

/// "Opened the app with Wi-Fi off, turned it on, nothing happened for a while."
@MainActor
final class WiFiRecoveryTests: XCTestCase {
    /// Throws "Wi-Fi is turned off" until switched on; counts calls.
    final class SwitchableScanner: WiFiScanning, @unchecked Sendable {
        private let lock = NSLock()
        private var _on = false
        private var _calls = 0
        var on: Bool {
            get { lock.withLock { _on } }
            set { lock.withLock { _on = newValue } }
        }
        var calls: Int { lock.withLock { _calls } }

        func scan() async throws -> ScanSnapshot {
            let on = lock.withLock { _calls += 1; return _on }
            guard on else { throw WiFiScanError.wifiOff }
            return MockScanner.sampleSnapshot()
        }
    }

    final class ManualEvents: WiFiEventSource, @unchecked Sendable {
        let stream: AsyncStream<Void>
        let continuation: AsyncStream<Void>.Continuation
        init() { (stream, continuation) = AsyncStream<Void>.makeStream() }
        func events() -> AsyncStream<Void> { stream }
        func fire() { continuation.yield() }
    }

    private func makeMonitor(_ scanner: SwitchableScanner, events: ManualEvents?) -> Monitor {
        let defaults = UserDefaults(suiteName: "WiFiRecoveryTests-\(UUID())")!
        let settings = AppSettings(defaults: defaults)
        settings.scanInterval = 300 // worst case: 5 min interval
        return Monitor(scanner: scanner, settings: settings, location: LocationAuthorizer(),
                       notifier: Notifier { _, _, _ in }, events: events, eventSettle: .milliseconds(100))
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    func testTurningWiFiOnScansWithinSeconds() async {
        let scanner = SwitchableScanner()
        let events = ManualEvents()
        let monitor = makeMonitor(scanner, events: events)
        monitor.start()

        let failed = await waitUntil { monitor.lastError != nil }
        XCTAssertTrue(failed, "first scan should report Wi-Fi off")
        XCTAssertNil(monitor.latest)

        scanner.on = true
        events.fire()
        let recovered = await waitUntil { monitor.latest != nil }
        XCTAssertTrue(recovered, "a Wi-Fi event should trigger a scan right away, not after the 5 min interval")
        XCTAssertNil(monitor.lastError)
    }

    func testEventBurstIsDebouncedIntoOneScan() async {
        let scanner = SwitchableScanner()
        let events = ManualEvents()
        let monitor = makeMonitor(scanner, events: events)
        monitor.start()
        _ = await waitUntil { monitor.lastError != nil }
        XCTAssertEqual(scanner.calls, 1)

        scanner.on = true
        events.fire(); events.fire(); events.fire() // power, link, SSID
        _ = await waitUntil { monitor.latest != nil }
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(scanner.calls, 2)
    }

    func testWiFiOffDoesNotBlockManualRescan() async {
        let scanner = SwitchableScanner()
        let monitor = makeMonitor(scanner, events: nil)
        monitor.start()
        _ = await waitUntil { monitor.lastError != nil }

        // Nothing was scanned, so the 30 s floor doesn't apply and Rescan is enabled.
        XCTAssertLessThanOrEqual(monitor.nextAllowedScan, .now)
        scanner.on = true
        monitor.rescan()
        let recovered = await waitUntil { monitor.latest != nil }
        XCTAssertTrue(recovered)
    }
}
