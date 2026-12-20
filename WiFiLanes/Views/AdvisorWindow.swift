import SwiftUI

/// The Channels page of the main window: spectrum chart + ranked options.
struct AdvisorWindow: View {
    @Environment(Monitor.self) private var monitor
    @State private var band: Band?
    @State private var showingHelp = false

    private var selectedBand: Band { band ?? monitor.connection?.channel.band ?? .ghz5 }

    var body: some View {
        let analysis = monitor.analysis(for: selectedBand)

        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SegmentedControl(
                        options: Band.allCases.map { ($0.label, $0) },
                        selection: Binding(get: { selectedBand }, set: { band = $0 })
                    )
                    .frame(width: 260)
                    Spacer()
                    if let region = monitor.region.displayName {
                        Label(region, systemImage: "globe")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Channel rules in use. Change in Settings › Router › Region.")
                    }
                    let weak = analysis.networks.filter { !$0.isOwn && $0.averageRSSI < ChannelChart.weakDBm }.count
                    Text("\(analysis.networks.count) network\(analysis.networks.count == 1 ? "" : "s") · averaged over \(analysis.scanCount) scan\(analysis.scanCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(weak > 0 ? "\(weak) weaker than \(ChannelScorer.format(dBm: ChannelChart.weakDBm)) are drawn faint: they barely affect the score." : "")
                }

                if analysis.scanCount == 0, let error = monitor.lastError {
                    ContentUnavailableView(error, systemImage: "wifi.slash")
                } else if analysis.scanCount == 0 {
                    ContentUnavailableView("Waiting for the first scan", systemImage: "wifi",
                                           description: Text("Results appear after WiFi Lanes finishes its first scan."))
                } else {
                    ChannelChart(analysis: analysis)
                        .frame(minHeight: 320)
                    legend
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            sidebar(analysis)
                .frame(width: 290)
        }
        .padding(20)
        .sheet(isPresented: $showingHelp) {
            RouterHelpSheet(routerAddress: RouterAddress.current(interface: monitor.connection?.interfaceName ?? "en0"))
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem("Your network", color: .blue)
            legendItem("Strongest interferer", color: .orange)
            legendItem("Overlaps you", color: .orange.opacity(0.55))
            legendItem("Neighbor", color: .gray)
            legendItem("Recommended", color: .recommended, dashed: true)
        }
        .font(.caption)
        .padding(.leading, 48)
    }

    private func legendItem(_ title: String, color: Color, dashed: Bool = false) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3)
                .fill(dashed ? .clear : color.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 2] : [])))
                .frame(width: 12, height: 12)
            Text(title)
        }
    }

    @ViewBuilder
    private func sidebar(_ analysis: BandAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Best options on \(analysis.band.label)")
                .font(.headline)

            // Without a scan every channel would look empty and score 100.
            if analysis.scanCount > 0 {
                ForEach(Self.cards(for: analysis)) { option in
                    OptionCard(option: option, isTopPick: option.channel == analysis.recommendation?.option.channel)
                }
            } else {
                Text("No scan results yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let rec = analysis.recommendation, analysis.scanCount > 0 {
                let title = Text("Why \(rec.shouldSwitch || analysis.current == nil ? "" : "stay on ")\(rec.option.channel.shortLabel):").bold()
                Text("\(title) \(rec.explanation)")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            }

            Spacer(minLength: 0)

            Button("How to change your router channel") { showingHelp = true }
                .controlSize(.large)
                .frame(maxWidth: .infinity)
        }
    }

    /// Up to two non-overlapping alternatives (so the list isn't 149/40, 149/20, 153/20…), plus
    /// the current channel, which is always shown.
    static func cards(for analysis: BandAnalysis, alternatives: Int = 2) -> [ChannelOption] {
        var picked: [ChannelOption] = []
        let target = analysis.current == nil ? alternatives + 1 : alternatives
        for option in analysis.options where !option.isCurrent {
            guard picked.count < target else { break }
            if picked.contains(where: { ChannelMath.overlapMHz($0.span, option.span) > 0 }) { continue }
            picked.append(option)
        }
        // If staying put is the recommendation, the current channel leads the list.
        if let current = analysis.current {
            if analysis.recommendation?.shouldSwitch == false {
                picked.insert(current, at: 0)
            } else {
                picked.append(current)
            }
        }
        return picked
    }
}

struct RouterHelpSheet: View {
    /// Nil when it can't be read; the steps then explain how to find it.
    var routerAddress: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var steps: [String] { signInSteps + [
        "Look for Wireless, Wi-Fi or WLAN settings, then the 5 GHz (or 2.4 GHz / 6 GHz) section. Some routers hide it under Advanced.",
        "Change Channel from Auto to the recommended number and set Channel Width (or Bandwidth) to the recommended width.",
        "If the router offers DFS channels separately, enable them only if you picked a DFS channel.",
        "Save or Apply. Devices reconnect within a few seconds; WiFi Lanes picks up the new channel on its next scan.",
    ] }

    private var signInSteps: [String] {
        if let routerAddress {
            ["Click Open Router Page below (\(routerAddress)) and sign in. The password is often on a label on the router."]
        } else {
            ["Find your router's address: System Settings › Wi-Fi › Details… › TCP/IP › Router (often 192.168.0.1 or 192.168.1.1).",
             "Open that address in a browser and sign in. The password is often on a label on the router."]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How to change your router channel")
                .font(.title3.bold())
            Text("Menus differ by manufacturer, but the steps are usually the same. If your router uses an app (mesh systems often do), look for the same settings there.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1).").bold().monospacedDigit()
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                if let routerAddress, let url = RouterAddress.url(for: routerAddress) {
                    Button("Open Router Page", systemImage: "safari") { openURL(url) }
                        .help(url.absoluteString)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}

#Preview {
    AdvisorWindow()
        .environment(Monitor.preview())
        .frame(width: 960, height: 640)
}

#Preview("Router help") {
    RouterHelpSheet(routerAddress: "192.168.1.1")
}
