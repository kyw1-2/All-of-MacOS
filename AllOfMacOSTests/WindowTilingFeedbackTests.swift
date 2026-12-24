import XCTest
@testable import AllOfMacOS

@MainActor
final class WindowTilingFeedbackTests: XCTestCase {
    /// Never query AX, the real display arrangement or a focused window.
    func testEveryLayoutWaitsForItsOwnResult() {
        for layout in CustomSnapZone.Layout.allCases {
            for expected in [false, true] {
                var finish: ((Bool) -> Void)?
                var results: [AOMTone] = []
                AOMTilingGeometry.apply(layout, perform: { action, reply in
                    XCTAssertNil(finish)
                    XCTAssertTrue(action.isEnabled)
                    if layout == .center {
                        XCTAssertEqual(action.actionType, .customSnapWindow)
                        XCTAssertEqual(action.parameters.snapX, 0.15)
                        XCTAssertEqual(action.parameters.snapY, 0.15)
                        XCTAssertEqual(action.parameters.snapWidth, 0.7)
                        XCTAssertEqual(action.parameters.snapHeight, 0.7)
                    } else if layout == .nextDisplay {
                        XCTAssertEqual(action.actionType, .moveWindowNextMonitorAndMaximize)
                    }
                    finish = reply
                }) { success in
                    results.append(ModernWindowSnappingView.tileResult(layout, success: success, displayCount: 2).tone)
                }
                XCTAssertTrue(results.isEmpty, layout.rawValue)
                finish?(expected)
                XCTAssertEqual(results, [expected ? .success : .danger], layout.rawValue)
            }
        }
    }

    func testCancellationAndLateSuccessDoNotAnnounceATile() {
        var reply: ((Bool) -> Void)?
        let runner = ActionSequenceRunner(perform: { _, done in reply = done })
        var results: [Bool] = []
        AOMTilingGeometry.apply(.leftHalf, perform: { action, done in
            runner.run([action], completion: done)
        }) { results.append($0) }
        XCTAssertNotNil(reply)
        XCTAssertTrue(results.isEmpty)
        runner.cancel()
        reply?(true)
        XCTAssertEqual(results, [false])
    }

    func testOneDisplayExplainsWhyTheNextDisplayActionFailed() {
        var answers = 0
        AOMTilingGeometry.apply(.nextDisplay, perform: { _, done in done(false) }) { success in
            answers += 1
            let result = ModernWindowSnappingView.tileResult(.nextDisplay, success: success, displayCount: 1)
            XCTAssertEqual(result.tone, .warning)
            XCTAssertTrue(result.message.contains("second display"))
        }
        // 9.3.1: without an answer nothing above was checked.
        XCTAssertEqual(answers, 1)
    }
}
