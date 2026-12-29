import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.3 (U6): how changes are kept and what the buttons are called.
@MainActor
final class AOM93SaveTests: XCTestCase {
    func testWhatIsMissingIsSaidUntilItIsThere() {
        let name = AOMSaveButton.Missing(message: "Type a name."), step = AOMSaveButton.Missing(message: "Add a step.")
        XCTAssertNil(AOMSaveButton.said(nil, missing: [name, step]), "Not before it was pressed.")
        XCTAssertEqual(AOMSaveButton.said("Type a name.", missing: [name, step]), "Type a name.")
        XCTAssertNil(AOMSaveButton.said("Type a name.", missing: [step]))
        XCTAssertTrue(" \n".aomIsBlank)
        XCTAssertFalse(" a".aomIsBlank)
    }

    /// "Open…" was a sheet here, a menu there and System Settings elsewhere.
    func testAButtonNamesWhatItOpens() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        var bare: [String] = []
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["Button(\"Open…\")", "return \"Open…\"", "Button(\"Reset\")", "Button(\"Reset…\")"] where text.contains(word) {
                bare.append("\(file.lastPathComponent): \(word)")
            }
        }
        // "Reset" there: a counter back to 1, and one app's volume and effects.
        XCTAssertEqual(bare.filter { !["AnnotationEditor+Toolbar.swift: Button(\"Reset\")", "ApplicationAudioEffects.swift: Button(\"Reset\")"].contains($0) }, [])
    }
}
