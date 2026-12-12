import XCTest
@testable import AllOfMacOS

/// SwiftUI's action list is produced by the same builder for pointer users
/// and VoiceOver. Exercise the source contract without touching a real file.
final class FilesShelfActionParityTests: XCTestCase {
    func testUnavailableRowsKeepOnlyPathAndShelfActions() throws {
        let source = try String(contentsOf: AOMSourceTree.repository
            .appendingPathComponent("AllOfMacOS/Views/Files/FilesPageSections.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "struct FilesShelfItemRow: View"))
        let end = try XCTUnwrap(source.range(of: "// MARK: - Recent downloads", range: start.upperBound..<source.endIndex))
        let row = String(source[start.upperBound..<end.lowerBound])
        XCTAssertTrue(row.contains(".contextMenu { shelfActions(exists: exists) }"))
        XCTAssertTrue(row.contains(".accessibilityActions { shelfActions(exists: exists) }"))
        XCTAssertTrue(row.contains("if exists, NSApp.currentEvent?.clickCount == 2"))
        XCTAssertTrue(row.contains("guard item.exists else { return }"))
        let actions = try XCTUnwrap(row.range(of: "private func shelfActions(exists: Bool)"))
        let body = String(row[actions.upperBound...])
        let available = try XCTUnwrap(body.range(of: "if exists {"))
        let close = try XCTUnwrap(body.range(of: "\n        }", range: available.upperBound..<body.endIndex))
        let present = body[available.upperBound..<close.lowerBound]
        let always = body[close.upperBound...]
        for label in ["Open", "Quick Look", "Show in Finder"] {
            XCTAssertTrue(present.contains("Button(\"\(label)\""))
            XCTAssertFalse(always.contains("Button(\"\(label)\""))
        }
        for label in ["Copy Path", "Remove from Shelf"] {
            XCTAssertTrue(always.contains("Button(\"\(label)\""))
        }
    }
}
