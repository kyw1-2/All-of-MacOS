import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationSave913Tests: XCTestCase {
    func testSavingFindsTheSameNameThatRunsEvenWhenDisabled() throws {
        var stored = Trigger(name: "Old", input: .namedTrigger("  한글📎\n"))
        stored.isEnabled = false
        let key = "한글📎".decomposedStringWithCanonicalMapping
        let found = try XCTUnwrap(AutomationMCP.savedTrigger(named: key, in: [stored]))
        XCTAssertEqual(found.id, stored.id)
        XCTAssertFalse(found.isEnabled)
        XCTAssertNil(try AutomationMCP.savedTrigger(named: "Different", in: [stored]))
        let second = Trigger(name: "Other", input: .namedTrigger(key))
        XCTAssertThrowsError(try AutomationMCP.savedTrigger(named: key, in: [stored, second]))
    }
}
