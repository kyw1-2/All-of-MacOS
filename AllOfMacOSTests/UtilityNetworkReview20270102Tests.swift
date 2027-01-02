@testable import AllOfMacOS
import Foundation
import XCTest

final class UtilityNetworkReview20270102Tests: XCTestCase {
    func testMalformedProcessCannotOwnAnotherProcessesSockets() {
        let good = ",state,\nFirst.42,,\ntcp4 127.0.0.1:1000<->192.0.2.2:443,Established,"
        let broken = good + "\nBroken PID,,\ntcp4 127.0.0.1:1001<->192.0.2.3:443,Established,"
        XCTAssertNil(ConnectionMap.completeRows(broken, includeLoopback: true))
        XCTAssertEqual(ConnectionMap.parse(broken, includeLoopback: true).first?.connections.count, 1)
        XCTAssertNil(ConnectionMap.completeRows(good + "\ntcp4<-> 127.0.0.1:5,Established,", includeLoopback: true))
        XCTAssertNil(ConnectionMap.completeRows(good + "\nSecond.42,,", includeLoopback: true))
        XCTAssertNil(ConnectionMap.completeRows(good + "\ntcp4 127.0.0.1:5<->192.0.2.4:notaport,Established,", includeLoopback: true))
    }

    func testQuotedProcessNamesWildcardAndMappedLoopback() throws {
        let fixture = """
        ,state,
        "App, Name.42",,
        tcp4 *:22<->*:*,Listen,
        tcp6 ::1.2345<->::ffff:7f00:1.8080,Established,
        tcp4 127.0.0.1:9000<->192.0.2.1:443,Established,
        """
        let rows = try XCTUnwrap(ConnectionMap.completeRows(fixture, includeLoopback: true))
        XCTAssertEqual(rows.first?.name, "App, Name")
        XCTAssertEqual(rows.first?.connections.count, 2)
        XCTAssertEqual(ConnectionMap.completeRows(fixture, includeLoopback: false)?.first?.connections.count, 1)
        XCTAssertTrue(ConnectionMap.isLoopback("::ffff:7f00:1"))
        XCTAssertFalse(ConnectionMap.isLoopback("127.bad"))
    }

    func testCounterSamplesRejectDuplicatesMalformedAndImpossibleNumbers() {
        let header = ",bytes_in,bytes_out,\n"
        XCTAssertNil(AppTraffic.counters(header + "app.42,1,2,\napp.42,3,4,"))
        XCTAssertNil(AppTraffic.counters(header + "app.42,1,2,\nmalformed"))
        XCTAssertNil(AppTraffic.counters(header + "app.42,1e300,2,"))
        XCTAssertEqual(AppTraffic.counters(header + "\"App, Name.42\",4,8,")?[42]?.name, "App, Name")
        XCTAssertTrue(NetworkThroughput.format(Double.greatestFiniteMagnitude).hasSuffix("/s"))
        XCTAssertEqual(NetworkThroughput.format(.infinity), "—")
    }

    func testOldOrUnrequestedReadCannotSetNewWatchBaseline() {
        XCTAssertFalse(ConnectionMap.currentTicket(1, generation: 3, active: true))
        XCTAssertFalse(ConnectionMap.currentTicket(nil, generation: 3, active: true))
        XCTAssertFalse(ConnectionMap.currentTicket(3, generation: 3, active: false))
        XCTAssertTrue(ConnectionMap.currentTicket(3, generation: 3, active: true))
    }
}
