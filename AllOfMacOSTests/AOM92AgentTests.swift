import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 06-8): what a question to an agent waited for.
final class AOM92AgentTests: XCTestCase {
    func testASignatureIsCheckedAgainOnlyWhenTheAppChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Agent-\(UUID().uuidString)", isDirectory: true)
        let app = folder.appendingPathComponent("Agent.app"), contents = app.appendingPathComponent("Contents")
        for part in ["MacOS", "_CodeSignature"] {
            try FileManager.default.createDirectory(at: contents.appendingPathComponent(part), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let info: [String: Any] = ["CFBundleExecutable": "Agent", "CFBundleIdentifier": "com.example.agent", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try Data("run".utf8).write(to: contents.appendingPathComponent("MacOS/Agent"))
        let sealed = contents.appendingPathComponent("_CodeSignature/CodeResources")
        try Data("one".utf8).write(to: sealed)

        var checks = 0, answer = true
        let now = Date()
        func valid(after seconds: TimeInterval = 0) -> Bool {
            AOMCodeSignature.isStillValid(app, now: now.addingTimeInterval(seconds)) { _ in checks += 1; return answer }
        }
        XCTAssertTrue(valid()); XCTAssertTrue(valid(after: 60))
        XCTAssertEqual(checks, 1)
        XCTAssertTrue(valid(after: 3_700))
        XCTAssertEqual(checks, 2, "an hour later")
        try Data("another".utf8).write(to: sealed)
        answer = false
        XCTAssertFalse(valid(after: 3_701))
        XCTAssertFalse(valid(after: 3_702), "a failure isn't remembered as good")
        XCTAssertEqual(checks, 4)
    }
}
