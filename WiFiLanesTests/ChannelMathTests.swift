import XCTest
@testable import WiFiLanes

final class ChannelMathTests: XCTestCase {
    private func span(_ band: Band, _ ch: Int, _ w: ChannelWidth) -> FrequencySpan {
        ChannelMath.span(of: WiFiChannel(band: band, number: ch, width: w))
    }

    // MARK: 2.4 GHz

    func test24GHz20MHzSpans() {
        XCTAssertEqual(span(.ghz2_4, 1, .mhz20), FrequencySpan(lo: 2402, hi: 2422))
        XCTAssertEqual(span(.ghz2_4, 6, .mhz20), FrequencySpan(lo: 2427, hi: 2447))
        XCTAssertEqual(span(.ghz2_4, 14, .mhz20), FrequencySpan(lo: 2474, hi: 2494))
    }

    func test24GHzPartialOverlap() {
        let ch1 = span(.ghz2_4, 1, .mhz20), ch3 = span(.ghz2_4, 3, .mhz20), ch6 = span(.ghz2_4, 6, .mhz20)
        XCTAssertEqual(ChannelMath.overlapMHz(ch1, ch3), 10)
        XCTAssertEqual(ChannelMath.overlapMHz(ch3, ch6), 5)
        XCTAssertEqual(ChannelMath.overlapMHz(ch1, ch6), 0, "1 and 6 don't overlap")
        XCTAssertEqual(ChannelMath.gapMHz(ch1, ch6), 5)
    }

    func test24GHz40MHzSecondaryDirection() {
        XCTAssertEqual(span(.ghz2_4, 1, .mhz40), FrequencySpan(lo: 2402, hi: 2442), "ch 1–7 bond upward")
        XCTAssertEqual(span(.ghz2_4, 11, .mhz40), FrequencySpan(lo: 2432, hi: 2472), "ch 8–13 bond downward")
    }

    func test24GHzCandidatesAreOnly1_6_11() {
        let c = ChannelMath.candidates(band: .ghz2_4, maxWidth: .mhz80)
        XCTAssertEqual(c.map(\.number), [1, 6, 11])
        XCTAssertTrue(c.allSatisfy { $0.width == .mhz20 })
    }

    // MARK: 5 GHz

    func test5GHzBondedBlocksFromAnyPrimary() {
        XCTAssertEqual(span(.ghz5, 36, .mhz80), FrequencySpan(lo: 5170, hi: 5250))
        XCTAssertEqual(span(.ghz5, 40, .mhz80), FrequencySpan(lo: 5170, hi: 5250))
        XCTAssertEqual(span(.ghz5, 44, .mhz40), FrequencySpan(lo: 5210, hi: 5250))
        XCTAssertEqual(span(.ghz5, 153, .mhz40), FrequencySpan(lo: 5735, hi: 5775))
        XCTAssertEqual(span(.ghz5, 161, .mhz80), FrequencySpan(lo: 5735, hi: 5815))
        XCTAssertEqual(span(.ghz5, 173, .mhz80), FrequencySpan(lo: 5815, hi: 5895), "U-NII-4 block 165–177")
        XCTAssertEqual(span(.ghz5, 177, .mhz160), FrequencySpan(lo: 5735, hi: 5895))
    }

    func test160MHzSpans() {
        let s36 = span(.ghz5, 36, .mhz160), s64 = span(.ghz5, 64, .mhz160)
        XCTAssertEqual(s36, FrequencySpan(lo: 5170, hi: 5330))
        XCTAssertEqual(s64, s36, "any primary in the block maps to the same span")
        XCTAssertEqual(span(.ghz5, 124, .mhz160), FrequencySpan(lo: 5490, hi: 5650))
        XCTAssertEqual(s36.width, 4 * span(.ghz5, 36, .mhz40).width)
        XCTAssertEqual(ChannelMath.overlapMHz(s36, span(.ghz5, 60, .mhz20)), 20)
        XCTAssertEqual(ChannelMath.overlapMHz(span(.ghz5, 36, .mhz80), span(.ghz5, 60, .mhz20)), 0)
    }

    func test5GHzCandidateCounts() {
        let c80 = ChannelMath.candidates(band: .ghz5, maxWidth: .mhz80)
        // Every standard channel, including U-NII-4 (169–177).
        XCTAssertEqual(c80.filter { $0.width == .mhz20 }.count, 28)
        XCTAssertEqual(c80.filter { $0.width == .mhz40 }.map(\.number), [36, 44, 52, 60, 100, 108, 116, 124, 132, 140, 149, 157, 165, 173])
        XCTAssertEqual(c80.filter { $0.width == .mhz80 }.map(\.number), [36, 52, 100, 116, 132, 149, 165])
        XCTAssertFalse(c80.contains { $0.width == .mhz160 })
        let c160 = ChannelMath.candidates(band: .ghz5, maxWidth: .mhz160)
        XCTAssertEqual(c160.filter { $0.width == .mhz160 }.map(\.number), [36, 100, 149])
        // Classic US list (no U-NII-4): the original blocks.
        let us = ChannelMath.candidates(band: .ghz5, maxWidth: .mhz160, allowed: Regions.unitedStates.allowed(.ghz5))
        XCTAssertEqual(us.filter { $0.width == .mhz80 }.map(\.number), [36, 52, 100, 116, 132, 149])
        XCTAssertEqual(us.filter { $0.width == .mhz160 }.map(\.number), [36, 100])
    }

    func testDFS() {
        func dfs(_ ch: Int, _ w: ChannelWidth) -> Bool { ChannelMath.isDFS(WiFiChannel(band: .ghz5, number: ch, width: w)) }
        XCTAssertFalse(dfs(48, .mhz20))
        XCTAssertTrue(dfs(52, .mhz20))
        XCTAssertTrue(dfs(144, .mhz20))
        XCTAssertFalse(dfs(149, .mhz80))
        XCTAssertFalse(dfs(36, .mhz80))
        XCTAssertTrue(dfs(36, .mhz160), "36/160 extends into 52–64")
        XCTAssertFalse(ChannelMath.isDFS(WiFiChannel(band: .ghz6, number: 53, width: .mhz20)))
    }

    // MARK: 6 GHz

    func test6GHzSpans() {
        XCTAssertEqual(ChannelMath.centerFrequency(band: .ghz6, channel: 1), 5955)
        XCTAssertEqual(ChannelMath.centerFrequency(band: .ghz6, channel: 233), 7115)
        XCTAssertEqual(span(.ghz6, 37, .mhz80), FrequencySpan(lo: 6105, hi: 6185), "ch 37 is in block 33–45")
        XCTAssertEqual(span(.ghz6, 5, .mhz160), FrequencySpan(lo: 5945, hi: 6105))
        XCTAssertEqual(span(.ghz6, 5, .mhz40), FrequencySpan(lo: 5945, hi: 5985))
    }

    func test6GHzCandidateCounts() {
        let c = ChannelMath.candidates(band: .ghz6, maxWidth: .mhz160)
        XCTAssertEqual(c.filter { $0.width == .mhz20 }.count, 59)
        XCTAssertEqual(c.filter { $0.width == .mhz40 }.count, 29)
        XCTAssertEqual(c.filter { $0.width == .mhz80 }.count, 14)
        XCTAssertEqual(c.filter { $0.width == .mhz160 }.count, 7)
    }

    // MARK: Misc

    func testUnknownWidthTreatedAs20MHz() {
        XCTAssertEqual(span(.ghz5, 44, .unknown), span(.ghz5, 44, .mhz20))
        XCTAssertEqual(span(.ghz2_4, 6, .unknown), span(.ghz2_4, 6, .mhz20))
    }

    func testChannelNumbersInSpan() {
        XCTAssertEqual(ChannelMath.channelNumbers(in: span(.ghz5, 149, .mhz40), band: .ghz5), [149, 153])
        XCTAssertEqual(ChannelMath.channelNumbers(in: span(.ghz5, 36, .mhz80), band: .ghz5), [36, 40, 44, 48])
    }

    func testPowerConversions() {
        XCTAssertEqual(ChannelMath.milliwatts(-30), 0.001, accuracy: 1e-12)
        XCTAssertEqual(ChannelMath.dBm(ChannelMath.milliwatts(-52) + ChannelMath.milliwatts(-52)), -48.99, accuracy: 0.01)
    }
}
