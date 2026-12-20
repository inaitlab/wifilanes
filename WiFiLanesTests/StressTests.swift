import SwiftUI
import XCTest
@testable import WiFiLanes

/// Crowded-environment checks: analysis cost and what the screens look like with 100+ networks.
/// Set QA_OUT to a folder to also write PNG renders of the main views.
@MainActor
final class StressTests: XCTestCase {
    private func history(_ n: Int, scans: Int = AppSettings.historyLength) -> [ScanSnapshot] {
        (0..<scans).map { DenseMockScanner.snapshot(count: n, scan: $0, date: Fixtures.t0.addingTimeInterval(Double($0) * 60)) }
    }

    private func monitor(_ n: Int) -> Monitor {
        let m = Monitor(scanner: DenseMockScanner(count: n), settings: AppSettings(defaults: UserDefaults(suiteName: "stress-\(n)")!),
                        location: LocationAuthorizer(), notifier: Notifier { _, _, _ in })
        for s in history(n) { m.ingest(s) }
        return m
    }

    private func ms(_ block: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        block()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    func testDensePopulationShape() {
        let nets = DenseMockScanner.population(count: 100, seed: 42)
        XCTAssertEqual(nets.count, 100)
        XCTAssertEqual(Set(nets.map(\.bssid)).count, 100, "BSSIDs unique")
        let byBand = Dictionary(grouping: nets, by: \.channel.band).mapValues(\.count)
        print("QA population by band:", byBand.map { "\($0.key.label)=\($0.value)" }.sorted())
    }

    func testAnalysisCostScalesLinearly() {
        var times: [Int: Double] = [:]
        for n in [100, 300, 1000] {
            let h = history(n)
            let region = ResolvedRegion.resolve(.automatic, latest: h.last)
            let t = ms {
                for band in Band.allCases {
                    _ = ChannelScorer.analyze(history: h, band: band, router: RouterLimits(maxWidth: .mhz160), region: region)
                }
            }
            let ingest = ms { _ = monitor(n) }
            let alerts = ms { _ = AlertRules.newInterferers(recent: Array(h[0..<4]), latest: h[4]) }
            times[n] = t
            print(String(format: "QA perf n=%4d  analyze(3 bands)=%7.1f ms  monitor 5×ingest=%7.1f ms  alerts=%5.1f ms", n, t, ingest, alerts))
        }
        // Main-thread budget: 100 networks must analyze well inside one frame-ish budget.
        XCTAssertLessThan(times[100]!, 100)
        // Linear-ish: 10× networks should cost well under 30× (quadratic would be ~100×).
        XCTAssertLessThan(times[1000]! / max(times[100]!, 0.01), 30)
    }

    func testChartRenderCostAt1000Networks() throws {
        let m = monitor(1000)
        let a = m.analysis(for: .ghz2_4)
        let t = ms {
            let r = ImageRenderer(content: ChannelChart(analysis: a).frame(width: 640, height: 380))
            _ = r.nsImage
        }
        print(String(format: "QA chart render n=1000 (2.4 GHz, %d networks) = %.0f ms", a.networks.count, t))
        XCTAssertLessThan(t, 2000)
    }

    func testSiblingSSIDsCountOnce() throws {
        let conn = Fixtures.connection(.ghz5, 36, .mhz80)
        let me = Fixtures.net("Mine", "aa:aa:aa:aa:aa:01", .ghz5, 36, .mhz80, -58)
        let main = Fixtures.net("N", "bb:bb:bb:bb:bb:10", .ghz5, 40, .mhz80, -60)
        let guest = Fixtures.net("N-guest", "bb:bb:bb:bb:bb:11", .ghz5, 40, .mhz80, -61)
        let one = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [me, main])], band: .ghz5)
        let two = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [me, main, guest])], band: .ghz5)
        XCTAssertEqual(two.current?.overlapping.count, 1)
        XCTAssertEqual(two.current?.overlapping.first?.name, "N", "the strongest SSID of the radio represents it")
        XCTAssertEqual(two.current?.score, one.current?.score, "a guest SSID adds no airtime of its own")
        // A different radio on the same channel still counts.
        let other = Fixtures.net("Other", "cc:cc:cc:cc:cc:10", .ghz5, 40, .mhz80, -61)
        let three = ChannelScorer.analyze(history: [Fixtures.snapshot(conn, [me, main, guest, other])], band: .ghz5)
        XCTAssertEqual(three.current?.overlapping.count, 2)
    }

    func testDenseAnalysisIsSane() throws {
        let m = monitor(100)
        let a = try XCTUnwrap(m.analysis)
        XCTAssertEqual(a.scanCount, 5)
        XCTAssertNotNil(a.recommendation)
        XCTAssertNotNil(a.current)
        XCTAssertEqual(a.networks.filter(\.isOwn).count, 1)
        // Every option's overlap list only holds networks of this band.
        XCTAssertTrue(a.options.allSatisfy { $0.overlapping.allSatisfy { $0.channel.band == .ghz5 } })
        print("QA dense 5 GHz: \(a.networks.count) networks, current \(a.current!.channel.shortLabel) score \(a.current!.score), overlapping \(a.current!.overlapping.count)")
        print("QA recommendation: \(a.recommendation!.headline) — \(a.recommendation!.reason)")
        for o in AdvisorWindow.cards(for: a) { print("QA card \(o.channel.label): \(o.score) · \(o.summary)") }
        let msg = AlertRules.newInterferenceMessage(a.networks.first { !$0.isOwn }!, channel: a.current!.channel, recommendation: a.recommendation)
        print("QA alert sample: \(msg.title) / \(msg.body)")
    }

    // MARK: Renders

    private func render<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false) throws {
        guard let out = ProcessInfo.processInfo.environment["QA_OUT"] else { throw XCTSkip("QA_OUT not set") }
        let renderer = ImageRenderer(content: view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
    }

    func testRenderDenseScreens() throws {
        for n in [100, 300] {
            let m = monitor(n)
            for band in Band.allCases {
                try render(ChannelChart(analysis: m.analysis(for: band)).padding(),
                           size: CGSize(width: 640, height: 380), name: "chart-\(n)-\(band.rawValue)")
            }
            let nav = AppNavigation()
            nav.tab = .channels
            try render(AdvisorWindow().environment(m).environment(nav), size: CGSize(width: 960, height: 680), name: "advisor-\(n)")
        }
        let m = monitor(100)
        // ScrollView doesn't render offscreen, so draw the Monitor page's cards directly.
        let a = m.analysis!
        try render(HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 16) { ConnectionCard(connection: m.connection!); InterferenceCard(current: a.current!) }
            VStack(alignment: .leading, spacing: 10) {
                RecommendationCard(recommendation: a.recommendation!) {}
                ForEach(AdvisorWindow.cards(for: a)) { OptionCard(option: $0, isTopPick: $0.channel == a.recommendation?.option.channel) }
            }
        }.padding(24), size: CGSize(width: 960, height: 640), name: "monitor-100")
        try render(MenuBarPopover().environment(m).environment(AppNavigation()), size: CGSize(width: 380, height: 640), name: "popover-100")
        try render(ChannelChart(analysis: m.analysis!).padding(), size: CGSize(width: 640, height: 380), name: "chart-100-dark", dark: true)
        try render(SettingsView().environment(m), size: CGSize(width: 460, height: 560), name: "settings-100")
    }
}
