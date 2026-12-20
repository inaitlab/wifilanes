import XCTest
@testable import WiFiLanes

/// Regression tests for scoring, history and alert edge cases.
@MainActor
final class ReviewFixesTests: XCTestCase {
    private let mine = "aa:aa:aa:aa:aa:01"

    private func own(_ band: Band, _ ch: Int, _ w: ChannelWidth, _ rssi: Int = -58) -> ScannedNetwork {
        Fixtures.net("Mine", mine, band, ch, w, rssi)
    }

    private func monitor(_ scanner: WiFiScanning = MockScanner(), location: LocationAuthorizer = LocationAuthorizer(),
                         scanRest: TimeInterval = 0.1, onAlert: @escaping (String) -> Void = { _ in }) -> Monitor {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "ReviewFixesTests-\(UUID())")!)
        return Monitor(scanner: scanner, settings: settings, location: location,
                       notifier: Notifier { _, title, _ in onAlert(title) }, eventSettle: .milliseconds(50),
                       scanRest: scanRest)
    }

    private func waitUntil(_ timeout: TimeInterval = 8, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end, !condition() { try? await Task.sleep(for: .milliseconds(50)) }
        return condition()
    }

    // MARK: Scoring

    func testClear24GHzChannelScores100AtAnyRouterWidth() {
        for width in [ChannelWidth?.none, .mhz20, .mhz40] {
            for current in [ChannelWidth.mhz20, .mhz40] {
                let snap = Fixtures.snapshot(Fixtures.connection(.ghz2_4, 6, current), [own(.ghz2_4, 6, current)])
                let a = ChannelScorer.analyze(history: [snap], band: .ghz2_4, router: RouterLimits(maxWidth: width))
                XCTAssertEqual(Set(a.options.map(\.score)), [100])
            }
        }
    }

    func testGuestNetworkWithChangedFirstOctetIsOwn() throws {
        // a8 → aa (locally administered bit) and a8 → ae, as routers do for guest/IoT SSIDs.
        let conn = Fixtures.connection(.ghz5, 36, .mhz80, bssid: "a8:11:22:33:44:50")
        func net(_ ssid: String, _ bssid: String, _ ch: Int = 36) -> ScannedNetwork {
            Fixtures.net(ssid, bssid, .ghz5, ch, .mhz80, -58)
        }
        let nets = ChannelScorer.aggregate(history: [Fixtures.snapshot(conn, [
            net("Mine", "a8:11:22:33:44:50"), net("Guest", "aa:11:22:33:44:50"), net("IoT", "ae:11:22:33:44:51"),
            net("Neighbor", "a8:11:22:33:45:50"), net("OtherRadio", "aa:11:22:33:44:52", 149),
        ])], connection: conn)
        XCTAssertEqual(Set(nets.filter(\.isOwn).compactMap(\.ssid)), ["Mine", "Guest", "IoT"])
    }

    func testNeighborGuestNetworkWithChangedFirstOctetCountsOnce() {
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let nets = ChannelScorer.aggregate(history: [Fixtures.snapshot(conn, [
            own(.ghz5, 36, .mhz80),
            Fixtures.net("Next", "b8:11:22:33:44:50", .ghz5, 36, .mhz80, -60),
            Fixtures.net("Next-guest", "ba:11:22:33:44:50", .ghz5, 36, .mhz80, -61),
        ])], connection: conn)
        XCTAssertEqual(ChannelScorer.foreignRadios(nets, band: .ghz5).map(\.ssid), ["Next"])
    }

    func testCurrentBlockIsNotItsOwnAlternative() throws {
        for primary in [36, 40, 44, 48] {
            let snap = Fixtures.snapshot(Fixtures.connection(.ghz5, primary, .mhz80), [own(.ghz5, primary, .mhz80)])
            let a = ChannelScorer.analyze(history: [snap], band: .ghz5)
            let span = try XCTUnwrap(a.current).span
            XCTAssertEqual(a.options.filter { $0.span == span }.map(\.channel.number), [primary])
            XCTAssertTrue(try XCTUnwrap(a.recommendation).reason.contains("149/80"))
        }
    }

    func testNeighborWithKnownBSSIDIsNeverOwn() {
        let neighbor = Fixtures.net("Neighbor", "bb:00:00:00:00:01", .ghz5, 36, .mhz80, -60)
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let nets = ChannelScorer.aggregate(history: [Fixtures.snapshot(conn, [neighbor])], connection: conn)
        XCTAssertEqual(nets.map(\.isOwn), [false])
    }

    func testWideningIsNotDescribedAsHalving() throws {
        var nets = [own(.ghz5, 36, .mhz20), Fixtures.net("Loud", "bb:00:00:00:00:01", .ghz5, 36, .mhz20, -45),
                    Fixtures.net("N157", "bb:00:00:00:01:01", .ghz5, 157, .mhz20, -60)]
        for ch in [44, 52, 60, 100, 108, 116, 124, 132, 140] {
            nets.append(Fixtures.net("N\(ch)", String(format: "cc:00:00:00:%02x:01", ch), .ghz5, ch, .mhz40, -50))
        }
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(Fixtures.connection(.ghz5, 36, .mhz20), nets)],
                                      band: .ghz5, region: ResolvedRegion.resolve(.fixed(Regions.unitedStates), latest: nil))
        let rec = try XCTUnwrap(a.recommendation)
        XCTAssertEqual(rec.option.channel.shortLabel, "149/40")
        XCTAssertFalse(rec.reason.contains("Halving"), rec.reason)
        XCTAssertTrue(rec.reason.contains("40 MHz is the cleaner choice here: 80 MHz would pick up interference (N157"), rec.reason)
    }

    func test24GHzShadingLeavesLegalChannelsClear() {
        func tick(_ ch: Int) -> Double { ChannelMath.centerFrequency(band: .ghz2_4, channel: ch) }
        XCTAssertEqual(ChannelMath.disallowedSpans(band: .ghz2_4, allowed: Set(1...11)), [FrequencySpan(lo: 2464.5, hi: 2482)])
        // One legal channel between two blocked ones stays unshaded.
        let spans = ChannelMath.disallowedSpans(band: .ghz2_4, allowed: Set(1...13).subtracting([5, 7]))
        XCTAssertEqual(spans.count, 2)
        XCTAssertFalse(spans.contains { $0.lo < tick(6) && $0.hi > tick(6) })
    }

    // MARK: Alerts

    func testNeighborMissingFromOneScanIsNotNew() {
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let neighbor = Fixtures.net("Neighbor", "bb:00:00:00:00:01", .ghz5, 36, .mhz80, -55)
        let with = Fixtures.snapshot(conn, [own(.ghz5, 36, .mhz80), neighbor])
        let without = Fixtures.snapshot(conn, [own(.ghz5, 36, .mhz80)])
        XCTAssertTrue(AlertRules.newInterferers(recent: [with, without], latest: with).isEmpty)
        XCTAssertEqual(AlertRules.newInterferers(recent: [without, without], latest: with).count, 1)
    }

    func testGrantingLocationDoesNotAlert() {
        var alerts: [String] = []
        let m = monitor { alerts.append($0) }
        m.ingest(Fixtures.redactedHistory(count: 1)[0])
        m.ingest(MockScanner.sampleSnapshot(date: Fixtures.t0.addingTimeInterval(60)))
        XCTAssertEqual(alerts, [])
        XCTAssertEqual(m.history.count, 2)
    }

    // MARK: History

    func testHistoryResetsOnNewNetworkOrLongGap() {
        let home = Fixtures.connection(.ghz5, 36, .mhz80)
        var cafe = home
        cafe.ssid = "Cafe"; cafe.bssid = "ee:00:00:00:00:01"
        let m = monitor()
        m.ingest(Fixtures.snapshot(home, [own(.ghz5, 36, .mhz80)]))
        m.ingest(Fixtures.snapshot(nil, [], minute: 1))
        m.ingest(Fixtures.snapshot(home, [own(.ghz5, 36, .mhz80)], minute: 6))
        XCTAssertEqual(m.history.count, 3, "a brief drop and a 5 min interval keep the history")
        m.ingest(Fixtures.snapshot(cafe, [], minute: 7))
        XCTAssertEqual(m.history.count, 1, "same channel, different network")
        m.ingest(Fixtures.snapshot(cafe, [], minute: 60))
        XCTAssertEqual(m.history.count, 1, "woke from sleep")
    }

    func testTurningWiFiOffClearsConnection() async {
        let scanner = WiFiRecoveryTests.SwitchableScanner()
        scanner.on = true
        let m = monitor(scanner)
        m.start()
        let connected = await waitUntil { m.connection != nil }
        XCTAssertTrue(connected)
        scanner.on = false
        m.wifiStateChanged()
        let cleared = await waitUntil { m.lastError != nil }
        XCTAssertTrue(cleared)
        XCTAssertNil(m.connection)
        XCTAssertNil(m.health)
        XCTAssertNil(m.analysis)
    }

    func testGrantingLocationRescans() async {
        let scanner = WiFiRecoveryTests.SwitchableScanner()
        scanner.on = true
        let location = LocationAuthorizer(live: false)
        location.update(.denied)
        let m = monitor(scanner, location: location)
        m.start()
        _ = await waitUntil { scanner.calls == 3 } // past the warm-up; the timer is a minute away
        location.update(.authorized)
        let rescanned = await waitUntil { scanner.calls == 4 }
        XCTAssertTrue(rescanned, "should not wait for the next timed scan")
    }

    // MARK: Location banner

    func testUnansweredLocationRequestOffersSettings() async throws {
        let location = LocationAuthorizer(live: false)
        XCTAssertEqual(location.bannerState, .notDetermined)
        location.requestFromUser(timeout: .milliseconds(20))
        let offered = await waitUntil { location.bannerState == .denied }
        XCTAssertTrue(offered)
        location.update(.authorized)
        XCTAssertEqual(location.bannerState, .authorized)
    }

    func testLocationBannerHiddenOnceNamesAreVisible() async {
        for redacted in [false, true] {
            let location = LocationAuthorizer(live: false)
            let snap = redacted ? Fixtures.redactedHistory(count: 1)[0] : MockScanner.sampleSnapshot()
            let m = monitor(MockScanner(snapshot: snap), location: location)
            XCTAssertTrue(m.showsLocationBanner)
            m.start()
            let scanned = await waitUntil { m.lastScanDate != nil }
            XCTAssertTrue(scanned)
            XCTAssertEqual(m.showsLocationBanner, redacted)
        }
    }
}
