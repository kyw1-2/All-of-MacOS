import XCTest
@testable import AllOfMacOS

@MainActor
final class AutomationSelection913Tests: XCTestCase {
    func testStoppedSelectionDoesNotReachTheActionAfterCopyCompletes() {
        var cancelled = false
        var pending: ((String?) -> Void)?
        var replies: [String?] = []
        SelectedTextReader.resolve(nil, isCancelled: { cancelled }, copy: { pending = $0 }) { replies.append($0) }
        cancelled = true
        pending?("late")
        XCTAssertEqual(replies, [nil])
        SelectedTextReader.resolve(nil, isCancelled: { cancelled }, copy: { _ in XCTFail("Copy after stop") }) { replies.append($0) }
        cancelled = false
        SelectedTextReader.resolve("지금📎", isCancelled: { cancelled }, copy: { _ in XCTFail("Unneeded copy") }) { replies.append($0) }
        XCTAssertEqual(replies, [nil, nil, "지금📎"])
    }
}
