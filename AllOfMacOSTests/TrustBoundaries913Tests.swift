import Foundation
import XCTest
@testable import AllOfMacOS

final class TrustBoundaries913Tests: XCTestCase {
    func testCaptureLinksShareOneBudgetButItNeverDelaysAStop() {
        var gate = AOMCaptureLinkGate()
        XCTAssertTrue(gate.admits(.captureFullscreen, now: 0))
        XCTAssertFalse(gate.admits(.captureText(keepsLineBreaks: true), now: 0.1))
        XCTAssertTrue(gate.admits(.openHistory, now: 0.2))
        XCTAssertTrue(gate.admits(.pauseRecording, now: 0.3))
        XCTAssertTrue(gate.admits(.stopRecording, now: 0.4))
        XCTAssertFalse(gate.admits(.recordScreen, now: 0.99))
        XCTAssertTrue(gate.admits(.recordScreen, now: 1))
    }

    func testProxyStartsFromTheCompleteApprovedSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = directory.appendingPathComponent(AOMLocalProxy.script)
        let bytes = Data("# approved fixture".utf8)
        try bytes.write(to: entry)
        let snapshot = try XCTUnwrap(AOMLocalProxy.scriptSnapshot(folder: directory))
        try Data("# newer fixture".utf8).write(to: entry, options: .atomic)
        let input = try snapshot.standardInput()
        defer { try? input.close() }
        XCTAssertEqual(try input.readToEnd(), bytes)
        try Data(repeating: 65, count: (4 << 20) + 1).write(to: entry)
        XCTAssertNil(AOMLocalProxy.scriptSnapshot(folder: directory), "Never approve a truncated prefix")
    }
}
