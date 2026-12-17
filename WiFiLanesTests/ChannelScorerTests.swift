import XCTest
@testable import WiFiLanes

final class ChannelScorerTests: XCTestCase {
    private func option(_ a: BandAnalysis, _ ch: Int, _ w: ChannelWidth) -> ChannelOption? {
        a.options.first { $0.channel.number == ch && $0.channel.width == w }
    }

    // MARK: Sample environment

    func testSampleRecommends149At40() throws {
        let a = ChannelScorer.analyze(history: Fixtures.sampleHistory(), band: .ghz5)
        let rec = try XCTUnwrap(a.recommendation)
        XCTAssertEqual(rec.option.channel, WiFiChannel(band: .ghz5, number: 149, width: .mhz40))
        XCTAssertTrue(rec.shouldSwitch)
        XCTAssertEqual(rec.headline, "Switch to channel 149 at 40 MHz")
        XCTAssertEqual(rec.option.score, 96)
        XCTAssertTrue(rec.reason.hasPrefix("No neighbors overlap 149–153."), rec.reason)
        XCTAssertTrue(rec.reason.contains("Halving the width"), rec.reason)
        XCTAssertEqual(a.options.first?.channel, rec.option.channel)
    }

    func testSampleCurrentChannel() throws {
        let a = ChannelScorer.analyze(history: Fixtures.sampleHistory(), band: .ghz5)
        let cur = try XCTUnwrap(a.current)
        XCTAssertEqual(cur.channel, WiFiChannel(band: .ghz5, number: 36, width: .mhz80))
        XCTAssertEqual(cur.overlapping.map(\.name), ["Aterm-8F21", "Buffalo-G-7A3C", "elecom-5g-2b"])
        XCTAssertEqual(cur.score, 39)
        XCTAssertEqual(cur.summary, "3 overlapping · strongest −52 dBm")
        XCTAssertEqual(ChannelScorer.health(current: cur, snr: 34).label, "Fair · congested")
        let why = try XCTUnwrap(a.recommendation?.explanation)
        XCTAssertTrue(why.contains("6 dB louder than your own router"), why)
        XCTAssertTrue(why.contains("empty in all 5 recent scans"), why)
    }

    func testSampleOptionSummaries() throws {
        let a = ChannelScorer.analyze(history: Fixtures.sampleHistory(), band: .ghz5)
        XCTAssertEqual(try XCTUnwrap(option(a, 149, .mhz40)).summary, "0 overlapping · nearest −84 dBm")
        let dfs = try XCTUnwrap(option(a, 116, .mhz40))
        XCTAssertEqual(dfs.summary, "0 overlapping · DFS, router must support it")
        XCTAssertEqual(dfs.score, 88)
        XCTAssertEqual(try XCTUnwrap(option(a, 149, .mhz80)).score, 84, "157/20 at −84 overlaps the 80 MHz block")
    }

    func testOwnBSSIDExcluded() throws {
        let a = ChannelScorer.analyze(history: Fixtures.sampleHistory(), band: .ghz5)
        XCTAssertEqual(a.ownNetwork?.ssid, "HomeNet-5G")
        XCTAssertFalse(try XCTUnwrap(a.current).overlapping.contains { $0.isOwn })
    }

    func testSiblingSSIDOnSameRadioExcluded() throws {
        var snap = MockScanner.sampleSnapshot(date: Fixtures.t0)
        snap.networks.append(Fixtures.net("HomeNet-Guest", "a4:2b:b0:1c:7e:91", .ghz5, 36, .mhz80, -58))
        let a = ChannelScorer.analyze(history: [snap], band: .ghz5)
        XCTAssertEqual(try XCTUnwrap(a.current).overlapping.count, 3)
    }

    func testRedactedScanStillFindsOwnNetworkAndRecommends() throws {
        let a = ChannelScorer.analyze(history: Fixtures.redactedHistory(), band: .ghz5)
        XCTAssertNotNil(a.ownNetwork)
        XCTAssertEqual(try XCTUnwrap(a.current).overlapping.count, 3)
        XCTAssertEqual(a.recommendation?.option.channel.shortLabel, "149/40")
    }

    // MARK: Edge cases

    func testEmptyHistory() {
        let a = ChannelScorer.analyze(history: [], band: .ghz5)
        XCTAssertNil(a.current)
        XCTAssertTrue(a.networks.isEmpty)
        XCTAssertEqual(a.options.first?.score, 100)
        XCTAssertEqual(a.recommendation?.headline, "Use channel 36 at 80 MHz")
    }

    func testEmptyScanWhileConnected() throws {
        let conn = Fixtures.connection(.ghz5, 149, .mhz80)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [])], band: .ghz5)
        let rec = try XCTUnwrap(a.recommendation)
        XCTAssertFalse(rec.shouldSwitch)
        XCTAssertEqual(rec.headline, "Stay on channel 149 at 80 MHz")
        XCTAssertEqual(a.current?.score, 100)
    }

    func testUnknownWidthNetworkCountsAs20MHz() throws {
        let conn = Fixtures.connection(.ghz5, 149, .mhz80)
        let unknown = Fixtures.net("Mystery", "bb:00:00:00:00:01", .ghz5, 157, .unknown, -60)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [unknown])], band: .ghz5)
        XCTAssertEqual(try XCTUnwrap(option(a, 157, .mhz20)).overlapping.count, 1)
        XCTAssertEqual(try XCTUnwrap(option(a, 161, .mhz20)).overlapping.count, 0)
        XCTAssertEqual(try XCTUnwrap(option(a, 149, .mhz40)).overlapping.count, 0)
    }

    func testUnknownWidthCurrentChannelIsScored() throws {
        let conn = Fixtures.connection(.ghz5, 44, .unknown)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [])], band: .ghz5)
        XCTAssertEqual(a.current?.channel.width, .unknown)
    }

    // MARK: 2.4 GHz

    func test24GHzPartialOverlapPenalized() throws {
        let conn = Fixtures.connection(.ghz2_4, 1, .mhz20)
        let ch3 = Fixtures.net("Partial", "bb:00:00:00:00:03", .ghz2_4, 3, .mhz20, -60)
        let ch6 = Fixtures.net("CoChannel", "bb:00:00:00:00:06", .ghz2_4, 6, .mhz20, -60)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [ch3, ch6])], band: .ghz2_4)

        // ch 3 puts half its energy in ch 1, doubled for being unaligned → same as a co-channel network.
        XCTAssertEqual(ChannelScorer.weight(network: ch3.channelSpan, candidate: Fixtures.span24(1)), 1.0)
        XCTAssertEqual(ChannelScorer.weight(network: ch6.channelSpan, candidate: Fixtures.span24(6)), 1.0)
        XCTAssertEqual(ChannelScorer.weight(network: ch3.channelSpan, candidate: Fixtures.span24(6)), 0.5)

        let c1 = try XCTUnwrap(option(a, 1, .mhz20)), c6 = try XCTUnwrap(option(a, 6, .mhz20)), c11 = try XCTUnwrap(option(a, 11, .mhz20))
        XCTAssertEqual(c1.interferenceDBm, -60, accuracy: 0.1)
        XCTAssertGreaterThan(c6.interferenceDBm, c1.interferenceDBm, "co-channel + partial is worst")
        XCTAssertEqual(c11.overlapping.count, 0)
        XCTAssertEqual(a.recommendation?.option.channel.number, 11)
        XCTAssertEqual(a.options.map(\.channel.width), [.mhz20, .mhz20, .mhz20])
    }

    // MARK: 160 MHz / 6 GHz

    func test160MHzCurrentConsiders160Candidates() throws {
        let conn = Fixtures.connection(.ghz5, 36, .mhz160)
        let n = Fixtures.net("Upper", "bb:00:00:00:00:60", .ghz5, 60, .mhz20, -65)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [n])], band: .ghz5)
        XCTAssertEqual(try XCTUnwrap(a.current).overlapping.count, 1)
        XCTAssertNotNil(option(a, 100, .mhz160))
        XCTAssertEqual(try XCTUnwrap(option(a, 36, .mhz80)).overlapping.count, 0)
        // 80 MHz is one halving below 160 → −4.
        XCTAssertEqual(try XCTUnwrap(option(a, 149, .mhz80)).score, 96)
    }

    func test6GHzScoring() throws {
        let conn = Fixtures.connection(.ghz6, 37, .mhz80)
        let n = Fixtures.net("SixE", "bb:00:00:00:00:66", .ghz6, 33, .mhz160, -55)
        let a = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [n])], band: .ghz6)
        XCTAssertEqual(try XCTUnwrap(a.current).overlapping.map(\.name), ["SixE"])
        XCTAssertFalse(a.options.contains(where: \.isDFS))
        let rec = try XCTUnwrap(a.recommendation)
        XCTAssertTrue(rec.shouldSwitch)
        XCTAssertEqual(ChannelMath.overlapMHz(rec.option.span, n.channelSpan), 0)
    }

    // MARK: Averaging

    func testAveragingDampsOneNoisyScan() throws {
        var history = Fixtures.sampleHistory()
        // A brief weak network on 149 in one scan out of five.
        history[2].networks.append(Fixtures.net("Passing-Hotspot", "cc:00:00:00:00:01", .ghz5, 149, .mhz20, -88))

        let averaged = ChannelScorer.analyze(history: history, band: .ghz5)
        XCTAssertEqual(averaged.recommendation?.option.channel.shortLabel, "149/40")
        let blip = try XCTUnwrap(averaged.networks.first { $0.ssid == "Passing-Hotspot" })
        XCTAssertEqual(blip.averageRSSI, -95, accuracy: 0.1, "−88 dBm seen in 1 of 5 scans averages to −95 dBm")
        XCTAssertEqual(blip.seenInScans, 1)
        XCTAssertEqual(try XCTUnwrap(option(averaged, 149, .mhz40)).scansWithOverlap, 1)

        let single = ChannelScorer.analyze(history: [history[2]], band: .ghz5)
        XCTAssertLessThan(try XCTUnwrap(option(single, 149, .mhz40)).score,
                          try XCTUnwrap(option(averaged, 149, .mhz40)).score)
    }

    func testAggregationIsLinearMean() throws {
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let h = [-50, -60].enumerated().map { i, rssi in
            Fixtures.snapshot(conn, [Fixtures.net("N", "bb:00:00:00:00:01", .ghz5, 149, .mhz20, rssi)], minute: i)
        }
        let n = try XCTUnwrap(ChannelScorer.aggregate(history: h, connection: conn).first)
        // (1e-5 + 1e-6) / 2 mW → −52.6 dBm, not the dB mean of −55.
        XCTAssertEqual(n.averageRSSI, -52.6, accuracy: 0.05)
        XCTAssertEqual(n.latestRSSI, -60)
    }

    func testRedactedNetworksOnSameChannelStayDistinct() {
        let a = Fixtures.net(nil, nil, .ghz5, 36, .mhz20, -60)
        let b = Fixtures.net(nil, nil, .ghz5, 36, .mhz20, -70)
        let keys = ChannelScorer.keyed([a, b]).map(\.0)
        XCTAssertEqual(Set(keys).count, 2)
    }

    // MARK: Health

    func testHealthGrades() {
        XCTAssertEqual(ChannelScorer.health(current: nil, snr: 40).label, "Good · clear")
        XCTAssertEqual(ChannelScorer.health(current: nil, snr: 10).label, "Poor · weak signal")
    }

    func testDBmFormatting() {
        XCTAssertEqual(ChannelScorer.format(dBm: -52), "−52 dBm")
        XCTAssertEqual(ChannelScorer.format(dBm: -51.6), "−52 dBm")
    }
}

private extension ScannedNetwork {
    var channelSpan: FrequencySpan { ChannelMath.span(of: channel) }
}

extension Fixtures {
    static func span24(_ ch: Int) -> FrequencySpan {
        ChannelMath.span(of: WiFiChannel(band: .ghz2_4, number: ch, width: .mhz20))
    }
}

final class MixedRedactionTests: XCTestCase {
    /// Location granted mid-session: early scans are redacted, later ones aren't.
    private func mixedHistory() -> [ScanSnapshot] {
        Array(Fixtures.redactedHistory(count: 2)) + Fixtures.sampleHistory(count: 5).suffix(3)
    }

    func testMixedRedactionDoesNotDuplicateNetworks() throws {
        let a = ChannelScorer.analyze(history: mixedHistory(), band: .ghz5)
        XCTAssertEqual(a.networks.count, 8, "each network once, not once per redaction state")
        XCTAssertFalse(a.networks.contains { $0.name == "Unnamed network" })
        let cur = try XCTUnwrap(a.current)
        XCTAssertEqual(cur.overlapping.count, 3, "own router must not count as a neighbor")
        XCTAssertEqual(cur.score, 39)
    }
}

final class RegionTests: XCTestCase {
    /// Japan: 5 GHz is W52/W53/W56 only (36–144), no 149–165.
    static let japan5GHz = Set(Array(stride(from: 36, through: 64, by: 4)) + Array(stride(from: 100, through: 144, by: 4)))

    func testCandidatesRespectAllowedChannels() {
        let c = ChannelMath.candidates(band: .ghz5, maxWidth: .mhz80, allowed: Self.japan5GHz)
        XCTAssertFalse(c.contains { $0.number >= 149 })
        XCTAssertEqual(c.filter { $0.width == .mhz80 }.map(\.number), [36, 52, 100, 116, 132])
    }

    func testSampleInJapanDoesNotRecommend149() throws {
        let history = Fixtures.sampleHistory().map { s -> ScanSnapshot in
            var s = s
            s.allowedChannels = [.ghz5: Self.japan5GHz]
            return s
        }
        let a = ChannelScorer.analyze(history: history, band: .ghz5)
        let rec = try XCTUnwrap(a.recommendation)
        XCTAssertLessThan(rec.option.channel.number, 149)
        XCTAssertFalse(a.options.contains { $0.channel.number >= 149 })
        // 149–177, including U-NII-4.
        XCTAssertEqual(ChannelMath.disallowedSpans(band: .ghz5, allowed: Self.japan5GHz),
                       [FrequencySpan(lo: 5735, hi: 5895)])
    }
}

final class RouterLimitsTests: XCTestCase {
    /// NTT XG-100NE in Japan: 36–64 and 100–140 at 20 MHz (no 144), widest 80 MHz.
    private let xg100ne = RouterLimits(excludedChannels: [144], maxWidth: .mhz80)

    private func history() -> [ScanSnapshot] {
        Fixtures.sampleHistory().map { var s = $0; s.allowedChannels = [.ghz5: RegionTests.japan5GHz]; return s }
    }

    /// The candidates must reproduce the router's own channel menu at each width.
    func testCandidatesMatchRouterMenus() {
        let a = ChannelScorer.analyze(history: history(), band: .ghz5, router: xg100ne)
        /// Every 20 MHz channel covered by the options of one width = the router's menu at that width.
        func primaries(_ w: ChannelWidth) -> [Int] {
            Set(a.options.filter { $0.channel.width == w }
                .flatMap { ChannelMath.channelNumbers(in: $0.span, band: .ghz5) }).sorted()
        }
        let w52to56 = [36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112, 116, 120, 124, 128]
        XCTAssertEqual(primaries(.mhz80), w52to56, "80 MHz menu ends at 128")
        XCTAssertEqual(primaries(.mhz40), w52to56 + [132, 136], "40 MHz menu ends at 136")
        XCTAssertEqual(primaries(.mhz20), w52to56 + [132, 136, 140], "20 MHz menu ends at 140")
        XCTAssertFalse(a.options.contains { $0.channel.width == .mhz160 })
    }

    func testMaxWidthCapsCandidatesAndPenalties() throws {
        let a = ChannelScorer.analyze(history: history(), band: .ghz5, router: RouterLimits(maxWidth: .mhz40))
        XCTAssertFalse(a.options.contains { !$0.isCurrent && $0.channel.width > .mhz40 })
        // 40 MHz is the widest here, so a clean 40 MHz block loses only the DFS points.
        let dfs40 = try XCTUnwrap(a.options.first { $0.channel.number == 116 && $0.channel.width == .mhz40 })
        XCTAssertEqual(dfs40.score, 100 - ChannelScorer.dfsPenalty)
    }
}
