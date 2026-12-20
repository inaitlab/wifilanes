import Charts
import SwiftUI

/// Spectrum view: x = frequency (labelled by channel number), y = RSSI. Each network is drawn as
/// a block spanning its full bonded width, so an 80 MHz network is 4× wider than a 20 MHz one.
/// Swift Charts provides the axes and scales; the blocks are drawn in an overlay through the
/// chart proxy because chart marks can't combine a translucent fill, outline and rounded top.
struct ChannelChart: View {
    var analysis: BandAnalysis

    nonisolated static let rssiRange: ClosedRange<Double> = -95 ... -30

    var body: some View {
        Chart {
            // Invisible mark so the chart has content; scales are fixed below.
            RuleMark(y: .value("Floor", Self.rssiRange.lowerBound))
                .foregroundStyle(.clear)
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: Self.rssiRange)
        .chartXAxis {
            AxisMarks(values: ticks.map(\.frequency)) { value in
                AxisGridLine()
                AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                    if let f = value.as(Double.self), let tick = ticks.first(where: { $0.frequency == f }) {
                        Text("\(tick.channel)").fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [-95, -70, -50, -30]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(ChannelScorer.format(dBm: v)) }
                }
            }
        }
        .chartXAxisLabel("Channel", alignment: .center)
        .chartYAxisLabel("Signal")
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let plot = proxy.plotFrame.map({ geo[$0] }) {
                    blocks(proxy: proxy, plot: plot)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Drawing

    /// Maps frequencies/RSSI to overlay coordinates.
    private struct Layout {
        var proxy: ChartProxy
        var plot: CGRect
        var domain: ClosedRange<Double>

        func x(_ f: Double) -> CGFloat { plot.minX + (proxy.position(forX: f) ?? 0) }

        func y(_ rssi: Double) -> CGFloat {
            let clamped = min(max(rssi, ChannelChart.rssiRange.lowerBound), ChannelChart.rssiRange.upperBound)
            return plot.minY + (proxy.position(forY: clamped) ?? 0)
        }

        func rect(_ span: FrequencySpan, top: Double) -> CGRect {
            let lo = max(span.lo, domain.lowerBound), hi = min(span.hi, domain.upperBound)
            return CGRect(x: x(lo), y: y(top), width: max(x(hi) - x(lo), 1), height: plot.maxY - y(top))
        }
    }

    private func blocks(proxy: ChartProxy, plot: CGRect) -> some View {
        let layout = Layout(proxy: proxy, plot: plot, domain: domain)
        func rect(_ span: FrequencySpan, top: Double) -> CGRect { layout.rect(span, top: top) }
        return ZStack(alignment: .topLeading) {
            if analysis.band == .ghz5 {
                let r = rect(ChannelMath.dfsSpan, top: Self.rssiRange.upperBound)
                Rectangle()
                    .fill(.quaternary.opacity(0.5))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                Text("DFS channels (radar check)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .offset(x: r.minX + 6, y: r.minY + 5)
            }

            ForEach(routerExcludedSpans, id: \.lo) { span in
                let r = rect(span, top: Self.rssiRange.upperBound)
                Rectangle()
                    .fill(.secondary.opacity(0.08))
                    .frame(width: r.width, height: r.height)
                    .help("Not in your router's channel list (Settings › Your router).")
                    .offset(x: r.minX, y: r.minY)
            }

            ForEach(ChannelMath.disallowedSpans(band: analysis.band, allowed: analysis.allowedChannels), id: \.lo) { span in
                let r = rect(span, top: Self.rssiRange.upperBound)
                Rectangle()
                    .fill(.red.opacity(0.06))
                    .overlay(Rectangle().fill(.clear).border(.red.opacity(0.25), width: 1))
                    .frame(width: r.width, height: r.height)
                    .help("These channels aren't permitted in \(analysis.regionName ?? "your region") (Settings › Router › Region), so routers there can't use them.")
                    .offset(x: r.minX, y: r.minY)
                Text(r.width > 90 ? "Not allowed in \(analysis.regionName ?? "your region")" : "Not\nallowed")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: max(r.width - 8, 40), alignment: .leading)
                    .offset(x: r.minX + 4, y: r.minY + 5)
            }

            ForEach(sortedNetworks) { net in
                let r = rect(net.span, top: net.averageRSSI)
                let role = role(of: net)
                let faint = role == .neighbor && net.averageRSSI < Self.weakDBm
                UnevenRoundedRectangle(topLeadingRadius: min(6, r.width / 2), topTrailingRadius: min(6, r.width / 2))
                    .fill(role.color.opacity(role == .own ? 0.2 : fillOpacity))
                    .overlay(
                        UnevenRoundedRectangle(topLeadingRadius: min(6, r.width / 2), topTrailingRadius: min(6, r.width / 2))
                            .stroke(role.color.opacity(faint ? 0.35 : 1),
                                    lineWidth: role == .own || role == .interferer ? 2 : faint ? 1 : 1.5)
                    )
                    .frame(width: r.width, height: r.height)
                    .contentShape(.rect)
                    .help("\(net.name) · ch \(net.channel.number) (\(net.channel.width.label)) · \(ChannelScorer.format(dBm: net.averageRSSI)) avg")
                    .offset(x: r.minX, y: r.minY)
            }

            if let rec = analysis.recommendation?.option {
                let r = rect(rec.span, top: Self.rssiRange.upperBound)
                Rectangle()
                    .fill(Color.recommended.opacity(0.06))
                    .overlay(Rectangle().stroke(Color.recommended, style: StrokeStyle(lineWidth: 2, dash: [5, 3])))
                    .frame(width: r.width, height: r.height)
                    .allowsHitTesting(false)
                    .offset(x: r.minX, y: r.minY)
                label("Best: \(rec.channel.shortLabel)", color: .recommended)
                    .fixedSize()
                    .frame(width: 140, alignment: r.midX > plot.maxX - 70 ? .trailing : .center)
                    .offset(x: min(r.midX - 70, plot.maxX - 140), y: r.minY + 22)
            }

            ForEach(labelledNetworks, id: \.0.id) { net, text, color in
                let r = rect(net.span, top: net.averageRSSI)
                label(text, color: color)
                    .fixedSize()
                    .offset(x: r.minX + 5, y: r.minY - 16)
            }
        }
        .frame(width: plot.maxX, height: plot.maxY, alignment: .topLeading)
    }

    private func label(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 3)
            .background(.background.opacity(0.75), in: .rect(cornerRadius: 3))
            .allowsHitTesting(false)
    }

    // MARK: Data

    /// Channels legal here but switched off in Settings › Your router.
    private var routerExcludedSpans: [FrequencySpan] {
        let valid = Set(ChannelMath.validChannels(analysis.band))
        let legal = analysis.allowedChannels ?? valid
        return ChannelMath.disallowedSpans(band: analysis.band,
                                           allowed: valid.subtracting(analysis.routerExcluded.intersection(legal)))
    }

    /// Neighbors weaker than this are drawn faint: they barely affect the score.
    nonisolated static let weakDBm = -80.0

    enum Role { case own, interferer, overlapping, neighbor
        var color: Color {
            switch self {
            case .own: .blue
            case .interferer: .orange
            case .overlapping: .orange.opacity(0.55)
            case .neighbor: .gray
            }
        }
    }

    private var overlappingIDs: Set<String> { Set(analysis.current?.overlapping.map(\.id) ?? []) }

    private func role(of net: AggregatedNetwork) -> Role {
        if net.isOwn { return .own }
        if net.id == analysis.strongestInterferer?.id { return .interferer }
        if overlappingIDs.contains(net.id) { return .overlapping }
        return .neighbor
    }

    /// Translucent fills stack up: with many networks, thin them so outlines stay readable
    /// instead of merging into a solid wall.
    private var fillOpacity: Double { min(0.2, max(0.04, 4 / Double(max(analysis.networks.count, 1)))) }

    /// Neighbors tallest first (so smaller blocks stay visible), then overlapping ones, the
    /// interferer, then us on top.
    private var sortedNetworks: [AggregatedNetwork] {
        let overlapping = overlappingIDs
        func layer(_ n: AggregatedNetwork) -> Int {
            if n.isOwn { return 3 }
            if n.id == analysis.strongestInterferer?.id { return 2 }
            return overlapping.contains(n.id) ? 1 : 0
        }
        // Our router's other networks (guest) share our block: drawing them looks like a second "you".
        let own = analysis.ownNetwork?.id
        return analysis.networks.filter { !$0.isOwn || $0.id == own }.sorted {
            layer($0) != layer($1) ? layer($0) < layer($1) : $0.averageRSSI > $1.averageRSSI
        }
    }

    private var labelledNetworks: [(AggregatedNetwork, String, Color)] {
        var result: [(AggregatedNetwork, String, Color)] = []
        if let s = analysis.strongestInterferer { result.append((s, s.name, Role.interferer.color)) }
        if let own = analysis.ownNetwork { result.append((own, "You", Role.own.color)) }
        return result
    }

    private var domain: ClosedRange<Double> {
        let channels = ChannelMath.validChannels(analysis.band)
        let first = ChannelMath.span(of: WiFiChannel(band: analysis.band, number: channels.first!, width: .mhz20))
        let last = ChannelMath.span(of: WiFiChannel(band: analysis.band, number: channels.last!, width: .mhz20))
        // Include anything wider that hangs past the edges (e.g. 2.4 GHz 40 MHz).
        let lo = min(first.lo, analysis.networks.map(\.span.lo).min() ?? first.lo)
        let hi = max(last.hi, analysis.networks.map(\.span.hi).max() ?? last.hi)
        // Padding keeps the first/last tick labels from being clipped.
        return (lo - 8) ... (hi + 16)
    }

    private var ticks: [(channel: Int, frequency: Double)] {
        let numbers: [Int] = switch analysis.band {
        case .ghz2_4: Array(1...13)
        case .ghz5: [36, 52, 100, 116, 132, 149, 165, 177]
        case .ghz6: Array(stride(from: 1, through: 233, by: 32))
        }
        return numbers.map { ($0, ChannelMath.centerFrequency(band: analysis.band, channel: $0)) }
    }

    /// A summary, not a list: with 100 networks a per-network label takes minutes to hear.
    private var accessibilitySummary: String {
        var parts = ["Channel chart, \(analysis.band.label), \(analysis.networks.count) networks"]
        if let own = analysis.ownNetwork { parts.append("your network on channel \(own.channel.shortLabel)") }
        if let cur = analysis.current, !cur.overlapping.isEmpty {
            parts.append("\(cur.overlapping.count) overlapping your channel")
        }
        if let s = analysis.strongestInterferer {
            parts.append("strongest interferer \(s.name) at \(Int(s.averageRSSI.rounded())) dBm")
        }
        if let rec = analysis.recommendation { parts.append("best option \(rec.option.channel.shortLabel), score \(rec.option.score)") }
        return parts.joined(separator: ", ")
    }
}

#Preview {
    ChannelChart(analysis: Monitor.preview().analysis!)
        .padding()
        .frame(width: 620, height: 360)
}

#Preview("Router with a guest network, 2.4 GHz") {
    let conn = ConnectionInfo(interfaceName: "en0", ssid: "Home", bssid: "a8:11:22:33:44:50",
                              channel: WiFiChannel(band: .ghz2_4, number: 1, width: .mhz20), rssi: -55, noise: -96, txRate: 229, phyMode: .ax)
    func net(_ ssid: String, _ bssid: String, _ ch: Int, _ rssi: Int) -> ScannedNetwork {
        ScannedNetwork(ssid: ssid, bssid: bssid, channel: WiFiChannel(band: .ghz2_4, number: ch, width: .mhz20), rssi: rssi, noise: -96)
    }
    let snap = ScanSnapshot(date: .now, connection: conn, networks: [
        net("Home", "a8:11:22:33:44:50", 1, -56), net("Home-guest", "aa:11:22:33:44:50", 1, -61),
        net("Neighbor", "b8:00:00:00:00:01", 1, -81), net("Other", "b8:00:00:00:01:01", 6, -65),
    ])
    return ChannelChart(analysis: ChannelScorer.analyze(history: [snap], band: .ghz2_4))
        .padding()
        .frame(width: 620, height: 360)
}
