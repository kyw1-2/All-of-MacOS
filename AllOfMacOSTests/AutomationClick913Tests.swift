import XCTest
@testable import AllOfMacOS

final class AutomationClick913Tests: XCTestCase {
    func testFailedImageClickStillReleasesAndDoesNotClaimSuccess() {
        for down in [false, true] {
            for up in [false, true] {
                var posted: [String] = []
                let ok = ImageTemplateAutomation.click(
                    press: { posted.append("down"); return down },
                    release: { posted.append("up"); return up })
                XCTAssertEqual(posted, ["down", "up"])
                XCTAssertEqual(ok, down && up)
            }
        }
    }
}
