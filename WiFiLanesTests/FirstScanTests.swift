import XCTest
@testable import WiFiLanes

/// What shows before and during the first scans after launch.
@MainActor
final class FirstScanTests: XCTestCase {
    /// Scans are slow and miss networks; the system's recent results are instant.
    final class SlowScanner: WiFiScanning, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        var calls: Int { lock.withLock { _calls } }

        func scan() async throws -> ScanSnapshot {
            lock.withLock { _calls += 1 }
            try await Task.sleep(for: .milliseconds(400))
            var s = MockScanner.sampleSnapshot()
            s.networks = Array(s.networks.prefix(2))
            return s
        }

        func cached() async -> ScanSnapshot? { MockScanner.sampleSnapshot() }
    }

    private func monitor(_ scanner: WiFiScanning, onAlert: @escaping (String) -> Void = { _ in }) -> Monitor {
        Monitor(scanner: scanner, settings: AppSettings(defaults: UserDefaults(suiteName: "FirstScanTests-\(UUID())")!),
                location: LocationAuthorizer(live: false), notifier: Notifier { _, title, _ in onAlert(title) },
                eventSettle: .milliseconds(50), scanRest: 0.1)
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end, !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    func testRecentResultsShowDuringFirstScanThenGiveWay() async {
        let scanner = SlowScanner()
        let m = monitor(scanner)
        m.start()
        let shown = await waitUntil(0.35) { m.analysis != nil }
        XCTAssertTrue(shown, "should not wait for the scan")
        XCTAssertNotNil(m.connection)
        XCTAssertNil(m.lastScanDate, "recent results aren't a scan of ours")

        let first = await waitUntil { m.lastScanDate != nil }
        XCTAssertTrue(first)
        XCTAssertEqual(m.history.count, 2, "they fill in what the first scan missed")

        let warm = await waitUntil { scanner.calls == 3 && !m.isScanning }
        XCTAssertTrue(warm)
        XCTAssertEqual(m.history.count, 3)
        XCTAssertTrue(m.history.allSatisfy { $0.networks.count == 2 }, "dropped once there are 3 scans")

        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(scanner.calls, 3, "then back to the normal interval")
    }

    func testNoNewNetworkAlertDuringFirstScans() {
        var alerts: [String] = []
        let m = monitor(MockScanner()) { alerts.append($0) }
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let me = Fixtures.net("Mine", "aa:aa:aa:aa:aa:01", .ghz5, 36, .mhz80, -58)
        func net(_ i: Int) -> ScannedNetwork { Fixtures.net("N\(i)", "bb:00:00:00:0\(i):01", .ghz5, 36, .mhz80, -55) }
        m.ingest(Fixtures.snapshot(conn, [me]))
        m.ingest(Fixtures.snapshot(conn, [me, net(1)], minute: 1))
        m.ingest(Fixtures.snapshot(conn, [me, net(1)], minute: 2))
        XCTAssertEqual(alerts, [])
        m.ingest(Fixtures.snapshot(conn, [me, net(1), net(2)], minute: 3))
        XCTAssertEqual(alerts.count, 1)
    }

    func testWarmUpScansDoNotRushTheLowSNRAlert() {
        var alerts: [String] = []
        let m = monitor(MockScanner()) { alerts.append($0) }
        var snap = MockScanner.sampleSnapshot()
        snap.connection?.rssi = -80
        for seconds in [0.0, 12, 24, 84] {
            snap.date = Fixtures.t0.addingTimeInterval(seconds)
            m.ingest(snap)
        }
        XCTAssertEqual(alerts, [])
        snap.date = Fixtures.t0.addingTimeInterval(144)
        m.ingest(snap)
        XCTAssertEqual(alerts.count, 1)
    }

    func testRepeatedAccessPointCountsOnce() {
        let n = Fixtures.net("N", "bb:bb:bb:bb:bb:10", .ghz5, 36, .mhz80, -60)
        var weaker = n
        weaker.rssi = -63
        let nets = ChannelScorer.aggregate(history: [Fixtures.snapshot(nil, [weaker, n, n])], connection: nil)
        XCTAssertEqual(nets.count, 1)
        XCTAssertEqual(nets[0].averageRSSI, -60, accuracy: 0.01)
        XCTAssertEqual(nets[0].seenInScans, 1)
    }
}
