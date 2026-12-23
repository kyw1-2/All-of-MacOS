import AppKit
import Combine
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 15): the main window's frame, its sidebar and Settings.
@MainActor
final class AOM92ShellTests: XCTestCase {
    /// 15-33: a small window doesn't overrule the row size of System Settings.
    func testAChosenLargeSidebarStaysLargeInASmallWindow() {
        XCTAssertTrue(AOMSidebar.isShort(height: 640))
        XCTAssertFalse(AOMSidebar.isShort(height: 800))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .medium))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .small))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: true, chosen: .large))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: false, chosen: .medium))
    }
}
