import XCTest
@testable import AllOfMacOS

@MainActor
final class AutomationFlags913Tests: XCTestCase {
    func testNumericJSONCannotEnableDisableOrMute() throws {
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("[1,0,true,false,null]".utf8)) as? [Any])
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: values[0], existing: false))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: values[1], existing: true))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: values[2], existing: false))
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: values[3], existing: true))
        for bad in [values[0], values[1], values[4], "true" as Any] {
            XCTAssertThrowsError(try AutomationMCP.call("automation_save_named_trigger", ["name": "Flag", "enabled": bad])) {
                XCTAssertTrue($0.localizedDescription.contains("enabled"))
            }
            if #available(macOS 14.2, *) {
                XCTAssertThrowsError(try AutomationMCP.call("automation_set_app_mute", ["muted": bad])) {
                    XCTAssertTrue($0.localizedDescription.contains("muted"))
                }
            }
        }
    }
}
