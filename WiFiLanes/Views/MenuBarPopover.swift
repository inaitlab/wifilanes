import SwiftUI

struct MenuBarPopover: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @State private var tab = AppNavigation.Tab.monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            SegmentedControl(options: [("Monitor", .monitor), ("Channels", .channels)], selection: $tab)
                .onChange(of: tab) { _, new in
                    guard new == .channels else { return }
                    openAdvisor()
                    tab = .monitor
                }

            if monitor.showsLocationBanner {
                LocationBanner(state: monitor.location.bannerState) { monitor.location.requestFromUser() }
            }

            if let connection = monitor.connection {
                ConnectionCard(connection: connection)
                if let analysis = monitor.analysis {
                    if let current = analysis.current {
                        InterferenceCard(current: current)
                    }
                    if let rec = analysis.recommendation {
                        RecommendationCard(recommendation: rec, onCompare: openAdvisor)
                    }
                }
            } else {
                MonitorPlaceholder()
            }

            footer
        }
        .padding(16)
        .frame(width: 380)
    }

    // MARK: Sections

    private var header: some View {
        HStack {
            Text("WiFi Lanes")
                .font(.system(size: 15, weight: .bold))
            Spacer()
            if let health = monitor.health {
                StatusPill(health: health)
            }
        }
    }


    private var footer: some View {
        VStack(spacing: 0) {
            Divider().padding(.bottom, 10)
            HStack {
                ScanStatusText()
                Spacer()
                RescanButton()
                Button {
                    NSApp.activate()
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
            }
            .controlSize(.small)
            HStack {
                Button("Open WiFi Lanes") { openMain(.monitor) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .help("Quit WiFi Lanes")
            }
            .controlSize(.small)
            .padding(.top, 8)
        }
    }

    private func openAdvisor() { openMain(.channels) }

    private func openMain(_ tab: AppNavigation.Tab) {
        navigation.tab = tab
        NSApp.activate()
        openWindow(id: MainWindow.id)
    }
}

struct StatusPill: View {
    var health: HealthStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(health.level.color).frame(width: 8, height: 8)
            Text(health.label)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(health.level.color.opacity(0.12), in: .capsule)
    }
}

/// Shown instead of the connection card while scanning, on error, or when not connected.
struct MonitorPlaceholder: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        VStack(spacing: 6) {
            if let error = monitor.lastError {
                Image(systemName: "wifi.slash").font(.title2).foregroundStyle(.secondary)
                Text(error).font(.callout)
            } else if monitor.isScanning || monitor.latest == nil {
                ProgressView().controlSize(.small)
                Text("Scanning…").font(.callout).foregroundStyle(.secondary)
            } else {
                Image(systemName: "wifi.exclamationmark").font(.title2).foregroundStyle(.secondary)
                Text("Not connected to a Wi-Fi network").font(.callout)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }
}

/// "Last scan 12 s ago · every 60 s", ticking every second.
struct ScanStatusText: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(text(now: context.date))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func text(now: Date) -> String {
        let every = "every \(Self.format(seconds: monitor.settings.effectiveScanInterval))"
        if monitor.lastScanDate == nil, monitor.latest != nil { return "Showing recent results while scanning…" }
        guard let last = monitor.lastScanDate else { return "Waiting for first scan · \(every)" }
        let ago = max(0, Int(now.timeIntervalSince(last)))
        return "Last scan \(Self.format(seconds: ago)) ago · \(every)"
    }

    static func format(seconds: Int) -> String {
        seconds < 120 ? "\(seconds) s" : "\(seconds / 60) min"
    }
}

/// Rescan, disabled until the 30 s minimum since the last scan has passed.
struct RescanButton: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Button(monitor.isScanning ? "Scanning…" : "Rescan") { monitor.rescan() }
                .disabled(monitor.isScanning || context.date < monitor.nextAllowedScan)
                .help(context.date < monitor.nextAllowedScan
                      ? "Scans are limited to one every \(AppSettings.minimumScanInterval) s"
                      : "Scan now")
        }
    }
}

struct ConnectionCard: View {
    var connection: ConnectionInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(connection.ssid ?? "Network name hidden")
                        .font(.system(size: 14, weight: .semibold))
                    Text("BSSID \(connection.bssid ?? "hidden")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Text(connection.phyMode.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    MetricTile(label: "Band", value: connection.channel.band.label)
                    MetricTile(label: "Channel", value: connection.channel.label)
                    MetricTile(label: "Tx rate", value: "\(Int(connection.txRate.rounded())) Mbps")
                }
                GridRow {
                    MetricTile(label: "Signal", value: ChannelScorer.format(dBm: connection.rssi))
                    MetricTile(label: "Noise", value: connection.noise.map { ChannelScorer.format(dBm: $0) } ?? "–")
                    MetricTile(label: "SNR", value: connection.snr.map { "\($0) dB" } ?? "–")
                }
            }
        }
        .card()
    }
}

struct LocationBanner: View {
    var state: LocationAuthorizer.State
    var onAllow: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "location.slash")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Network names are hidden")
                    .fontWeight(.semibold)
                Text(state == .denied
                     ? "macOS only shares Wi-Fi names with apps that have Location access. Turn on WiFi Lanes in System Settings › Privacy & Security › Location Services. Channels and signal levels still work."
                     : "macOS only shares Wi-Fi names with apps that have Location access. Channels and signal levels work without it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if state == .denied {
                    Button("Open Location Settings") { NSWorkspace.shared.open(LocationAuthorizer.settingsURL) }
                } else {
                    Button("Allow Location Access", action: onAllow)
                }
            }
            .font(.callout)
            .controlSize(.small)
        }
        .card(tint: .gray)
    }
}

#Preview("Popover") {
    MenuBarPopover()
        .environment(Monitor.preview())
        .environment(AppNavigation())
}

#Preview("Location denied") {
    LocationBanner(state: .denied) {}
        .padding()
        .frame(width: 380)
}
