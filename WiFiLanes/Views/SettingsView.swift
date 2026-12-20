import SwiftUI

struct SettingsView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        @Bindable var settings = monitor.settings

        // Standard macOS tabbed Settings: each page stays short enough for any screen.
        TabView {
            Form {
                Section("Scanning") {
                    Picker("Scan every", selection: $settings.scanInterval) {
                        ForEach(AppSettings.scanIntervals, id: \.self) { s in
                            Text(s < 60 ? "\(s) s" : "\(s / 60) min").tag(s)
                        }
                    }
                    Text("Recommendations average the last \(AppSettings.historyLength) scans.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("App") {
                    Toggle("Show in menu bar", isOn: $settings.showMenuBarIcon)
                    Toggle("Launch at login", isOn: $settings.launchAtLogin)
                    if let error = settings.launchAtLoginError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .settingsPage()
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section {
                    Toggle("New interference on my channel", isOn: $settings.notifyNewInterference)
                    Toggle("Low signal-to-noise ratio", isOn: $settings.notifyLowSNR)
                    Stepper("SNR alert threshold: \(settings.snrThreshold) dB", value: $settings.snrThreshold, in: 10...40)
                        .disabled(!settings.notifyLowSNR)
                } footer: {
                    Text("Alerts when a neighbor stronger than \(ChannelScorer.format(dBm: AlertRules.newInterfererThresholdDBm)) starts overlapping your channel, or SNR stays below the threshold for \(AlertRules.lowSNRScans) scans. At most one alert of each kind every 30 minutes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .settingsPage()
            .tabItem { Label("Notifications", systemImage: "bell") }

            Form {
                RegionSection(settings: settings, monitor: monitor)
                RouterSection(settings: settings, monitor: monitor)
            }
            .settingsPage()
            .tabItem { Label("Router", systemImage: "wifi.router") }
        }
        .onChange(of: settings.scanInterval) { monitor.restartLoop() }
        .onChange(of: settings.routerExcludedChannels) { monitor.reanalyze() }
        .onChange(of: settings.routerMaxWidth) { monitor.reanalyze() }
        .onChange(of: settings.regionID) { monitor.reanalyze() }
    }
}

private extension View {
    /// Grouped form sized to its content, so each tab gets its own compact height.
    func settingsPage() -> some View {
        formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Which country's channel rules apply: Automatic follows the Mac's radio, or pick one to plan
/// for a router somewhere else.
private struct RegionSection: View {
    @Bindable var settings: AppSettings
    var monitor: Monitor

    private var automaticLabel: String {
        let auto = ResolvedRegion.resolve(.automatic, latest: monitor.latest)
        return auto.shortName.map { "Automatic (\($0))" } ?? "Automatic"
    }

    private var footer: String {
        switch settings.regionChoice {
        case .automatic:
            let auto = ResolvedRegion.resolve(.automatic, latest: monitor.latest)
            let source = auto.displayName.map { "Using \($0)." } ?? "Your Mac hasn't reported a region yet, so every channel is considered."
            return "\(source) Pick a region to plan for a router in another country."
        case .fixed(let region):
            return [region.note, "Typical rules only; check your local regulations."].compactMap { $0 }.joined(separator: " ")
        }
    }

    var body: some View {
        Section {
            Picker("Region", selection: $settings.regionID) {
                Text(automaticLabel).tag(Regions.automaticID)
                Divider()
                ForEach(Regions.all) { Text($0.name).tag($0.id) }
            }
        } header: {
            Text("Region")
        } footer: {
            Text(footer)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Lets the user describe their router: the 20 MHz channels in its channel menu and its widest
/// width. Wider options follow from the 20 MHz list, so that's all a router menu needs.
private struct RouterSection: View {
    @Bindable var settings: AppSettings
    var monitor: Monitor

    @State private var band: Band?

    private var selectedBand: Band { band ?? monitor.connection?.channel.band ?? .ghz5 }

    /// Channels legal in this region (from the Mac), or every standard channel if unknown.
    private var channels: [Int] {
        let all = ChannelMath.validChannels(selectedBand)
        guard let allowed = monitor.region.allowed?[selectedBand] else { return all }
        return all.filter(allowed.contains)
    }

    private var widths: [ChannelWidth] {
        [.mhz20, .mhz40, .mhz80, .mhz160]
    }

    var body: some View {
        Section {
            SegmentedControl(options: Band.allCases.map { ($0.label, $0) },
                             selection: Binding(get: { selectedBand }, set: { band = $0 }))

            // Only 20 MHz is ever suggested on 2.4 GHz, so there is nothing to choose.
            if selectedBand != .ghz2_4 {
                Picker("Widest channel width", selection: Binding(
                    get: { settings.routerMaxWidth[selectedBand] },
                    set: { settings.routerMaxWidth[selectedBand] = $0 }
                )) {
                    Text("Automatic").tag(ChannelWidth?.none)
                    ForEach(widths, id: \.self) { Text($0.label).tag(ChannelWidth?.some($0)) }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Channels your router offers")
                    Spacer()
                    Button("Select All") { settings.routerExcludedChannels[selectedBand] = nil }
                        .controlSize(.small)
                        .disabled((settings.routerExcludedChannels[selectedBand] ?? []).isEmpty)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                    ForEach(channels, id: \.self) { ch in
                        Toggle("\(ch)", isOn: included(ch))
                            .toggleStyle(.button)
                            .controlSize(.small)
                            .help(ChannelMath.isDFS(WiFiChannel(band: selectedBand, number: ch, width: .mhz20))
                                  ? "Channel \(ch) (DFS)" : "Channel \(ch)")
                    }
                }
            }
        } header: {
            Text("Your router")
        } footer: {
            Text("Untick channels missing from your router's channel menu at 20 MHz. Wider options follow automatically: a 40, 80 or 160 MHz block is only suggested when every channel in it is ticked. Only channels legal in your region are listed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func included(_ ch: Int) -> Binding<Bool> {
        Binding(
            get: { !(settings.routerExcludedChannels[selectedBand] ?? []).contains(ch) },
            set: { on in
                var set = settings.routerExcludedChannels[selectedBand] ?? []
                if on { set.remove(ch) } else { set.insert(ch) }
                settings.routerExcludedChannels[selectedBand] = set.isEmpty ? nil : set
            }
        )
    }
}

#Preview {
    SettingsView()
        .environment(Monitor.preview())
}
