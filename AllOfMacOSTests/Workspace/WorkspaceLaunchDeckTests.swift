import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceLaunchDeckTests: XCTestCase {
    func testUnreadableHistoryOnlyOpensClipboardForReview() throws {
        for loading in [false, true] {
            let notice = try XCTUnwrap(WorkspaceStorageNotice(status: .unreadableArchive, loading: loading))
            XCTAssertEqual(notice, .review)
            XCTAssertEqual(notice.actionTitle, "Open Clipboard")
            var opened = 0
            notice.perform(openClipboard: { opened += 1 }, retry: { XCTFail("Unreadable history cannot be retried") })
            XCTAssertEqual(opened, 1)
            XCTAssertNil(WorkspaceStorageNotice(status: .ok, loading: loading))
        }
    }

    func testRetryIsOnlyOfferedForAnIdleTransientFailure() throws {
        let locked = try XCTUnwrap(WorkspaceStorageNotice(status: .transientFailure, loading: false))
        let reading = try XCTUnwrap(WorkspaceStorageNotice(status: .transientFailure, loading: true))
        XCTAssertEqual(locked.actionTitle, "Try Again")
        XCTAssertEqual(reading.actionTitle, "Open Clipboard")
        var retried = 0
        var opened = 0
        locked.perform(openClipboard: { opened += 1 }, retry: { retried += 1 })
        reading.perform(openClipboard: { opened += 1 }, retry: { retried += 1 })
        XCTAssertEqual(retried, 1)
        XCTAssertEqual(opened, 1)
    }
}
