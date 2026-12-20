import Foundation
import SystemConfiguration

/// The router's address on the Wi-Fi network, read from the system's network state (no traffic).
enum RouterAddress {
    /// Uses the Wi-Fi interface's own service rather than the default route, which can be a VPN
    /// or Ethernet.
    static func current(interface: String) -> String? {
        let pattern = "State:/Network/Service/[^/]+/IPv4" as CFString
        guard let services = SCDynamicStoreCopyMultiple(nil, nil, [pattern] as CFArray) as? [String: [String: Any]]
        else { return nil }
        return router(in: services, interface: interface)
    }

    static func router(in services: [String: [String: Any]], interface: String) -> String? {
        services.sorted { $0.key < $1.key }.lazy
            .filter { $0.value["InterfaceName"] as? String == interface }
            .compactMap { $0.value["Router"] as? String }
            .first { !$0.isEmpty }
    }

    static func url(for address: String) -> URL? { URL(string: "http://\(address)/") }
}
