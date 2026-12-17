import CoreLocation
import Observation

/// Location permission is only used to un-redact SSID/BSSID in CoreWLAN results.
/// The app never starts location updates.
@MainActor
@Observable
final class LocationAuthorizer: NSObject, CLLocationManagerDelegate {
    enum State { case notDetermined, authorized, denied }

    private(set) var state: State = .notDetermined
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        state = Self.map(manager.authorizationStatus)
    }

    func requestIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated { state = Self.map(status) }
    }

    private static func map(_ status: CLAuthorizationStatus) -> State {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: .authorized
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
}
