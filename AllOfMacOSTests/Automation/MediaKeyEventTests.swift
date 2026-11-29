import AppKit
import XCTest
@testable import AllOfMacOS

final class MediaKeyEventTests: XCTestCase {
    func testPlayKeyMakesBothMediaEvents() {
        let code: Int32 = 16
        let events = ActionExecutor.mediaKeyEvents(keyCode: code)
        XCTAssertEqual(events.map(\.type), [.systemDefined, .systemDefined])
        XCTAssertEqual(events.map(\.subtype.rawValue), [8, 8])
        XCTAssertEqual(events.map(\.data1), [Int(code) << 16 | 0xa00, Int(code) << 16 | 0xb00])
        XCTAssertEqual(events.compactMap(\.cgEvent).count, 2)
    }
}
