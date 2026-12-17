import SwiftUI

/// The app's main window: Monitor dashboard and Channels advisor, switched from the toolbar.
struct MainWindow: View {
    static let id = "main"

    @Environment(Monitor.self) private var monitor
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        @Bindable var navigation = navigation

        Group {
            switch navigation.tab {
            case .monitor: MonitorView()
            case .channels: AdvisorWindow()
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    ScanStatusText()
                    Spacer()
                    if let error = monitor.lastError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .background(.bar)
        }
        .navigationTitle("WiFi Lanes")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $navigation.tab) {
                    Text("Monitor").tag(AppNavigation.Tab.monitor)
                    Text("Channels").tag(AppNavigation.Tab.channels)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if let health = monitor.health {
                    StatusPill(health: health)
                }
                RescanButton()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
            }
        }
    }
}

/// Monitor page: connection on the left, interference + recommendation + top options on the right.
struct MonitorView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if monitor.location.state != .authorized {
                    LocationBanner(state: monitor.location.state) { monitor.location.requestIfNeeded() }
                }

                if let connection = monitor.connection, let analysis = monitor.analysis {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 16) {
                            ConnectionCard(connection: connection)
                            if let current = analysis.current {
                                InterferenceCard(current: current)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 16) {
                            if let rec = analysis.recommendation {
                                RecommendationCard(recommendation: rec) { navigation.tab = .channels }
                            }
                            topOptions(analysis)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    MonitorPlaceholder()
                }
            }
            .padding(24)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func topOptions(_ analysis: BandAnalysis) -> some View {
        let cards = AdvisorWindow.cards(for: analysis)
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Best options on \(analysis.band.label)")
                    .font(.headline)
                ForEach(cards) { option in
                    OptionCard(option: option, isTopPick: option.channel == analysis.recommendation?.option.channel)
                }
            }
        }
    }
}

#Preview("Monitor") {
    MainWindow()
        .environment(Monitor.preview())
        .environment(AppNavigation())
}

#Preview("Channels") {
    let nav = AppNavigation()
    nav.tab = .channels
    return MainWindow()
        .environment(Monitor.preview())
        .environment(nav)
}
