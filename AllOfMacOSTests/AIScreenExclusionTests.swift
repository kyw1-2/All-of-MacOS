import XCTest
import Darwin
@testable import AllOfMacOS

@MainActor
final class AIScreenExclusionTests: XCTestCase {
    func testWholeApplicationExclusionRequiresExactCurrentOwner() {
        struct App: Equatable {
            let pid: pid_t
            let label: String
        }
        let aom = App(pid: 42, label: "AOM")
        let unrelated = App(pid: 15, label: "AOM")
        let another = App(pid: 51, label: "Other")
        func owner(_ apps: [App], pid: pid_t = 42) -> App? {
            ScreenCaptureService.screenAttachmentOwner(in: apps, ownPID: pid, processID: { $0.pid })
        }
        XCTAssertEqual(owner([unrelated, aom, another]), aom)
        XCTAssertNil(owner([unrelated, another]), "No unfiltered fallback when own app was not listed")
        XCTAssertNil(owner([aom, aom]), "Ambiguous own identity fails closed")
        XCTAssertNil(owner([], pid: 42))
        XCTAssertNil(owner([aom, App(pid: 0, label: "Unknown")], pid: 0))
    }
}
