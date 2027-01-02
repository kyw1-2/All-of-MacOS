@testable import AOMCore
@testable import AllOfMacOS
import Foundation
import XCTest

@MainActor
final class UtilityConnectionWorkspace20270102Tests: XCTestCase {
    func testIPv6BindingScopeIsNotAReachabilityClaim() {
        XCTAssertEqual(ListeningSockets.scope(ipv6: Array(repeating: 0, count: 16)), .wildcard)
        XCTAssertEqual(ListeningSockets.scope(ipv6: Array(repeating: 0, count: 15) + [1]), .loopback)
        XCTAssertEqual(ListeningSockets.scope(ipv6: [UInt8](repeating: 0, count: 10) + [255, 255, 127, 0, 0, 1]), .loopback)
        XCTAssertEqual(ListeningSockets.scope(ipv6: [UInt8](repeating: 0, count: 10) + [255, 255, 0, 0, 0, 0]), .wildcard)
        XCTAssertEqual(ListeningSockets.scope(ipv6: [0x20, 0x01] + [UInt8](repeating: 0, count: 13) + [1]), .specific)
        XCTAssertEqual(ListeningSockets.scope(ipv6: []), .unknown)
        let endpoints = [
            ListeningEndpoint(port: 443, address: "::1", scope: .loopback),
            ListeningEndpoint(port: 443, address: "0.0.0.0", scope: .wildcard),
            ListeningEndpoint(port: 80, address: nil, scope: .unknown)
        ]
        XCTAssertEqual(ListeningSockets.ports(from: endpoints), [
            ListeningPort(port: 80, isOpenToNetwork: false), ListeningPort(port: 443, isOpenToNetwork: true)
        ])
    }

    func testCompleteConnectionObservationIncludesLoopbackOnlyInRequestedView() throws {
        let fixture = """
        ,state,
        Fixture.42,,
        tcp4 127.0.0.1:1000<->127.0.0.1:2000,Established,
        tcp4 10.0.0.2:2000<->192.0.2.1:443,Established,
        tcp4 *:3000<->*:*,Listen,
        """
        let connected = try XCTUnwrap(ConnectionMap.completeRows(fixture, includeLoopback: true))
        XCTAssertEqual(connected.first?.connections.count, 2)
        XCTAssertEqual(connected.first?.connections.first?.local, "127.0.0.1:1000")
        XCTAssertEqual(ConnectionMap.completeRows(fixture, includeLoopback: false)?.first?.connections.count, 1)
        XCTAssertNil(ConnectionMap.completeRows("Fixture.42,,", includeLoopback: true))
        XCTAssertEqual(ConnectionMap.completeRows(",state,", includeLoopback: true), [])
        XCTAssertTrue(ConnectionMap.isLoopback("::ffff:127.0.0.1"))
    }

    func testSamePIDAndNameCannotAttributeAnotherLaunchTraffic() {
        let before = AppTraffic.Reading(counters: [42: ("app", 10, 20), 43: ("other", 100, 200), 44: ("unknown", 10, 20)],
                                        time: 10, identities: [42: 1, 43: 2])
        let after = AppTraffic.Reading(counters: [42: ("app", 10000, 10000), 43: ("other", 200, 300), 44: ("unknown", 10000, 10000)],
                                       time: 12, identities: [42: 3, 43: 2])
        let rows = AppTraffic.rows(from: before, to: after)
        XCTAssertEqual(rows.first { $0.pid == 42 }?.total, 0)
        XCTAssertEqual(rows.first { $0.pid == 43 }?.received, 50)
        XCTAssertEqual(rows.first { $0.pid == 44 }?.total, 0)
        let focus = ConnectionsView.ProcessIdentity(pid: 42, started: 1)
        XCTAssertFalse(focus.matches(pid: 42, started: 3))
        XCTAssertFalse(focus.matches(pid: 42, started: nil))
        XCTAssertTrue(focus.matches(pid: 42, started: 1))
        XCTAssertNil(AppTraffic.counters(",unexpected,"))
    }
}
