import Observation

/// Which page the main window shows. Shared so the menu-bar popover can jump to Channels.
@MainActor
@Observable
final class AppNavigation {
    enum Tab: Hashable { case monitor, channels }

    var tab = Tab.monitor
}
