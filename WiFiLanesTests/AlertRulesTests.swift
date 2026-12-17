import XCTest
@testable import WiFiLanes

@MainActor
final class AlertRulesTests: XCTestCase {
    private let aterm = Fixtures.net("Aterm-8F21", "10:66:82:8f:21:04", .ghz5, 40, .mhz80, -52)

    private func sampleWithout(_ bssid: String) -> ScanSnapshot {
        var s = MockScanner.sampleSnapshot(date: Fixtures.t0)
        s.networks.removeAll { $0.bssid == bssid }
        return s
    }

    func testNewStrongNeighborOnMyChannelAlerts() throws {
        let before = sampleWithout(aterm.bssid!)
        let after = MockScanner.sampleSnapshot(date: Fixtures.t0.addingTimeInterval(60))
        let new = AlertRules.newInterferers(previous: before, latest: after)
        XCTAssertEqual(new.map(\.name), ["Aterm-8F21"])

        let rec = ChannelScorer.analyze(history: [after], band: .ghz5).recommendation
        let msg = AlertRules.newInterferenceMessage(new[0], channel: after.connection!.channel, recommendation: rec)
        XCTAssertEqual(msg.title, "New interference on channel 36")
        XCTAssertEqual(msg.body, "Aterm-8F21 appeared at −52 dBm, overlapping your network. Channel 149 at 40 MHz is clear.")
    }

    func testNoAlertForWeakOrNonOverlappingOrFirstScan() {
        let base = MockScanner.sampleSnapshot(date: Fixtures.t0)
        var weak = base
        weak.networks.append(Fixtures.net("Weak", "cc:00:00:00:00:01", .ghz5, 44, .mhz20, -75))
        XCTAssertTrue(AlertRules.newInterferers(previous: base, latest: weak).isEmpty, "−75 dBm is under the −70 threshold")

        var elsewhere = base
        elsewhere.networks.append(Fixtures.net("Elsewhere", "cc:00:00:00:00:02", .ghz5, 149, .mhz20, -50))
        XCTAssertTrue(AlertRules.newInterferers(previous: base, latest: elsewhere).isEmpty)

        XCTAssertTrue(AlertRules.newInterferers(previous: nil, latest: base).isEmpty)
        XCTAssertTrue(AlertRules.newInterferers(previous: base, latest: base).isEmpty, "already present")
    }

    func testNoAlertAfterChannelChange() {
        let before = sampleWithout(aterm.bssid!)
        var after = MockScanner.sampleSnapshot(date: Fixtures.t0)
        after.connection?.channel = WiFiChannel(band: .ghz5, number: 40, width: .mhz80)
        XCTAssertTrue(AlertRules.newInterferers(previous: before, latest: after).isEmpty)
    }

    func testLowSNRStreak() {
        var streak = 0
        for snr in [18, 17, 30, 16, 15] { streak = AlertRules.lowSNRStreak(previous: streak, snr: snr, threshold: 20) }
        XCTAssertEqual(streak, 2, "a good scan resets the streak")
        streak = AlertRules.lowSNRStreak(previous: streak, snr: 12, threshold: 20)
        XCTAssertEqual(streak, AlertRules.lowSNRScans)
    }

    func testDebounceOnePerKindPer30Minutes() {
        var sent: [String] = []
        let n = Notifier { _, title, _ in sent.append(title) }
        let t = Fixtures.t0
        XCTAssertTrue(n.post(.newInterference, title: "A", body: "", now: t))
        XCTAssertFalse(n.post(.newInterference, title: "B", body: "", now: t.addingTimeInterval(29 * 60)))
        XCTAssertTrue(n.post(.lowSNR, title: "C", body: "", now: t.addingTimeInterval(60)), "kinds debounce separately")
        XCTAssertTrue(n.post(.newInterference, title: "D", body: "", now: t.addingTimeInterval(30 * 60)))
        XCTAssertEqual(sent, ["A", "C", "D"])
    }

    func testMonitorPostsLowSNRAfterThreeScans() {
        var sent: [String] = []
        let defaults = UserDefaults(suiteName: "test-\(UUID())")!
        let m = Monitor(scanner: MockScanner(), settings: AppSettings(defaults: defaults),
                        location: LocationAuthorizer(), notifier: Notifier { _, title, _ in sent.append(title) })
        var snap = MockScanner.sampleSnapshot(date: Fixtures.t0)
        snap.connection?.rssi = -80   // SNR 12 dB with −92 noise
        for i in 0..<4 {
            snap.date = Fixtures.t0.addingTimeInterval(Double(i) * 60)
            m.ingest(snap)
        }
        XCTAssertEqual(sent, ["Weak Wi-Fi signal on channel 36"], "fires on the 3rd scan, 4th is debounced")
    }
}
