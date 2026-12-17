import XCTest
@testable import WiFiLanes

final class MultiRegionTests: XCTestCase {
    private func history(country: String? = nil, macAllowed: [Band: Set<Int>]? = nil) -> [ScanSnapshot] {
        Fixtures.sampleHistory().map {
            var s = $0
            s.countryCode = country
            s.allowedChannels = macAllowed
            return s
        }
    }

    // MARK: Region tables

    func testRegionTablesAreSubsetsOfStandardChannels() {
        for region in Regions.all {
            for (band, channels) in region.channels {
                XCTAssertTrue(channels.isSubset(of: Set(ChannelMath.validChannels(band))), "\(region.id) \(band)")
            }
            XCTAssertTrue(region.weatherRadarChannels.isSubset(of: region.allowed(.ghz5)), region.id)
        }
        XCTAssertEqual(Set(Regions.all.map(\.id)).count, Regions.all.count, "ids are unique")
    }

    func testCountryLookup() {
        XCTAssertEqual(Regions.region(countryCode: "jp")?.id, "JP")
        XCTAssertEqual(Regions.region(countryCode: "DE")?.id, "EU")
        XCTAssertEqual(Regions.region(countryCode: "CA")?.id, "US")
        XCTAssertEqual(Regions.region(countryCode: "GB")?.id, "GB")
        XCTAssertNil(Regions.region(countryCode: "ZZ"))
        XCTAssertNil(Regions.region(countryCode: ""))
        XCTAssertEqual(Regions.choice(id: "bogus"), .automatic, "unknown stored id falls back to Automatic")
    }

    // MARK: Resolution

    func testAutomaticPrefersMacListAndNamesCountry() {
        let mac: [Band: Set<Int>] = [.ghz5: RegionTests.japan5GHz]
        let r = ResolvedRegion.resolve(.automatic, latest: history(country: "JP", macAllowed: mac).last)
        XCTAssertEqual(r.allowed?[.ghz5], RegionTests.japan5GHz)
        XCTAssertNotNil(r.shortName)
        XCTAssertTrue(r.displayName?.contains("from your Mac") ?? false)
    }

    func testAutomaticFallsBackToCountryTable() {
        let r = ResolvedRegion.resolve(.automatic, latest: history(country: "DE").last)
        XCTAssertEqual(r.allowed?[.ghz5], Regions.europe.allowed(.ghz5))
        XCTAssertEqual(r.allowed?[.ghz6], Set(stride(from: 1, through: 93, by: 4)))
        XCTAssertEqual(r.weatherRadarChannels, [120, 124, 128])
    }

    func testUnknownRegionSticksToWidelySupportedChannels() {
        XCTAssertEqual(ResolvedRegion.resolve(.automatic, latest: history().last), .unknown)
        let a = ChannelScorer.analyze(history: history(), band: .ghz5, router: RouterLimits(maxWidth: .mhz160))
        XCTAssertFalse(a.options.contains { ChannelMath.channelNumbers(in: $0.span, band: .ghz5).contains(169) })
        let all = ResolvedRegion.resolve(.fixed(Regions.unrestricted), latest: nil)
        let b = ChannelScorer.analyze(history: history(), band: .ghz5, router: RouterLimits(maxWidth: .mhz160), region: all)
        XCTAssertTrue(b.options.contains { $0.channel == WiFiChannel(band: .ghz5, number: 149, width: .mhz160) })
    }

    func testFixedRegionOverridesMac() {
        // The Mac says Japan, the user plans for a US router: 149–165 come back.
        let mac: [Band: Set<Int>] = [.ghz5: RegionTests.japan5GHz]
        let h = history(country: "JP", macAllowed: mac)
        let us = ResolvedRegion.resolve(.fixed(Regions.unitedStates), latest: h.last)
        let a = ChannelScorer.analyze(history: h, band: .ghz5, region: us)
        XCTAssertEqual(a.recommendation?.option.channel, WiFiChannel(band: .ghz5, number: 149, width: .mhz40))
        let jp = ChannelScorer.analyze(history: h, band: .ghz5)
        XCTAssertFalse(jp.options.contains { $0.channel.number >= 149 })
    }

    // MARK: Per-region behavior

    func testChinaHasNo100To144AndNo6GHz() throws {
        let cn = ResolvedRegion.resolve(.fixed(Regions.china), latest: nil)
        let a = ChannelScorer.analyze(history: history(), band: .ghz5, region: cn)
        let candidates = a.options.filter { !$0.isCurrent }
        XCTAssertFalse(candidates.contains { (100...144).contains($0.channel.number) })
        XCTAssertTrue(candidates.contains { $0.channel.number == 149 })
        let six = ChannelScorer.analyze(history: history(), band: .ghz6, region: cn)
        XCTAssertTrue(six.options.isEmpty)
        XCTAssertNil(six.recommendation)
    }

    func testEurope6GHzIsLowerBandOnly() {
        let eu = ResolvedRegion.resolve(.fixed(Regions.europe), latest: nil)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(nil, [])], band: .ghz6,
                                      router: RouterLimits(maxWidth: .mhz160), region: eu)
        XCTAssertTrue(a.options.allSatisfy { $0.channel.number <= 93 })
        XCTAssertTrue(a.options.contains { $0.channel.width == .mhz160 })
    }

    func testAustraliaSkipsWeatherRadarBlock() {
        let au = ResolvedRegion.resolve(.fixed(Regions.australia), latest: nil)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(nil, [])], band: .ghz5, region: au)
        XCTAssertFalse(a.options.contains { $0.channel.number == 116 && $0.channel.width == .mhz80 })
        XCTAssertTrue(a.options.contains { $0.channel.number == 132 && $0.channel.width == .mhz40 })
    }

    func testWeatherRadarPenaltyInEurope() throws {
        let eu = ResolvedRegion.resolve(.fixed(Regions.europe), latest: nil)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(nil, [])], band: .ghz5, region: eu)
        let ch116 = try XCTUnwrap(a.options.first { $0.channel == WiFiChannel(band: .ghz5, number: 116, width: .mhz80) })
        let ch100 = try XCTUnwrap(a.options.first { $0.channel == WiFiChannel(band: .ghz5, number: 100, width: .mhz80) })
        XCTAssertTrue(ch116.isWeatherRadar)
        XCTAssertFalse(ch100.isWeatherRadar)
        XCTAssertEqual(ch100.score - ch116.score, ChannelScorer.weatherRadarPenalty)
        XCTAssertTrue(ch116.summary.contains("10-min"))
    }

    // MARK: 2.4 GHz channel plans

    func test24GHzPlanFollowsChannel13() {
        let us = ChannelMath.candidates(band: .ghz2_4, maxWidth: .mhz20, allowed: Regions.unitedStates.allowed(.ghz2_4))
        XCTAssertEqual(us.map(\.number), [1, 6, 11])
        let eu = ChannelMath.candidates(band: .ghz2_4, maxWidth: .mhz20, allowed: Regions.europe.allowed(.ghz2_4))
        XCTAssertEqual(eu.map(\.number), [1, 5, 6, 9, 11, 13])
    }

    func test24GHzChannel13WinsWhenOnlyItIsClear() {
        // 1, 6 and 9 busy: 11 still half-overlaps 9, 13 is clear (and legal only in some regions).
        let conn = Fixtures.connection(.ghz2_4, 6, .mhz20)
        let nets = [
            Fixtures.net("Mine", "aa:aa:aa:aa:aa:01", .ghz2_4, 6, .mhz20, -58),
            Fixtures.net("A", "bb:00:00:00:00:01", .ghz2_4, 1, .mhz20, -55),
            Fixtures.net("B", "bb:00:00:00:00:06", .ghz2_4, 6, .mhz20, -55),
            Fixtures.net("C", "bb:00:00:00:00:09", .ghz2_4, 9, .mhz20, -55),
        ]
        let eu = ResolvedRegion.resolve(.fixed(Regions.europe), latest: nil)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, nets)], band: .ghz2_4, region: eu)
        XCTAssertEqual(a.recommendation?.option.channel.number, 13)
        let us = ResolvedRegion.resolve(.fixed(Regions.unitedStates), latest: nil)
        let b = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, nets)], band: .ghz2_4, region: us)
        XCTAssertNotEqual(b.recommendation?.option.channel.number, 13)
    }

    // MARK: Bug fixes

    func testMissingNoiseDoesNotMeanWeakSignal() {
        var conn = Fixtures.connection(.ghz5, 36, .mhz80)
        conn.noise = nil
        XCTAssertNil(conn.snr)
        XCTAssertEqual(ChannelScorer.health(current: nil, snr: conn.snr).level, .good)
        XCTAssertEqual(AlertRules.lowSNRStreak(previous: 2, snr: conn.snr, threshold: 20), 0)
        XCTAssertTrue(AlertRules.lowSNRMessage(conn, threshold: 20).body.contains("not reported"))
    }

    @MainActor
    func testBriefDisconnectKeepsHistory() {
        let m = Monitor.preview(scans: 3)
        XCTAssertEqual(m.history.count, 3)
        m.ingest(ScanSnapshot(date: .now, connection: nil, networks: []))
        m.ingest(MockScanner.sampleSnapshot(date: .now.addingTimeInterval(60)))
        XCTAssertEqual(m.history.count, 5, "reconnecting to the same channel keeps the average")

        var moved = MockScanner.sampleSnapshot(date: .now.addingTimeInterval(120))
        moved.connection?.channel = WiFiChannel(band: .ghz5, number: 149, width: .mhz40)
        m.ingest(moved)
        XCTAssertEqual(m.history.count, 1, "a real channel change still resets")
    }

    func testHiddenNetworksAreNamedAndCounted() throws {
        XCTAssertEqual(ScannedNetwork.normalizedSSID("").hidden, true)
        XCTAssertEqual(ScannedNetwork.normalizedSSID("\0\0\0").hidden, true)
        XCTAssertNil(ScannedNetwork.normalizedSSID(" ").ssid)
        XCTAssertEqual(ScannedNetwork.normalizedSSID("Cafe").ssid, "Cafe")
        XCTAssertEqual(ScannedNetwork.normalizedSSID(nil).hidden, false, "nil = redacted, not hidden")

        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let me = Fixtures.net("Mine", "aa:aa:aa:aa:aa:01", .ghz5, 36, .mhz80, -58)
        var hidden = Fixtures.net(nil, "dd:dd:dd:dd:dd:01", .ghz5, 40, .mhz20, -50)
        hidden.isHidden = true
        let redacted = Fixtures.net(nil, nil, .ghz5, 44, .mhz20, -70)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [me, hidden, redacted])], band: .ghz5)
        let cur = try XCTUnwrap(a.current)
        XCTAssertEqual(cur.overlapping.map(\.name), ["Hidden network", "Unnamed network"])
        XCTAssertEqual(cur.strongest?.name, "Hidden network", "hidden networks still count as interference")
    }
}
