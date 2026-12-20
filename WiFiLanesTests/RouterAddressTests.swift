import XCTest
@testable import WiFiLanes

final class RouterAddressTests: XCTestCase {
    func testUsesWiFiServiceNotVPNOrEthernet() {
        let services: [String: [String: Any]] = [
            "a": ["InterfaceName": "utun4", "Router": "10.8.0.1"],
            "b": ["InterfaceName": "en5", "Router": "172.16.0.1"],
            "c": ["InterfaceName": "en0", "Router": "192.168.1.1"],
        ]
        XCTAssertEqual(RouterAddress.router(in: services, interface: "en0"), "192.168.1.1")
    }

    func testNoRouter() {
        XCTAssertNil(RouterAddress.router(in: ["a": ["InterfaceName": "en0"]], interface: "en0"))
        XCTAssertNil(RouterAddress.router(in: [:], interface: "en0"))
    }

    func testURL() {
        XCTAssertEqual(RouterAddress.url(for: "192.168.1.1")?.absoluteString, "http://192.168.1.1/")
    }
}
