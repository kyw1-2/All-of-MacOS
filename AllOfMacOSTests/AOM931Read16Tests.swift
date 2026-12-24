import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: the launcher's first third, read line by line.
@MainActor
final class AOM931Read16Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read16-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Installed apps

    /// Read from the file as it is now, also after an update replaced it.
    func testAnAppsIdentifierIsReadWithoutKeepingItsBundle() throws {
        let app = folder.appendingPathComponent("Tool.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        func write(_ id: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"],
                                               format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        try write("com.example.tool")
        XCTAssertEqual(PaletteApplications.readBundleID(app), "com.example.tool")
        try write("com.example.tool2")
        XCTAssertEqual(PaletteApplications.readBundleID(app), "com.example.tool2")
        XCTAssertNil(PaletteApplications.readBundleID(folder.appendingPathComponent("Gone.app")))
    }

    /// The quick way out for a plain name turns away nothing that was found.
    func testAppNamesAreFoundAsBefore() {
        let names = ["Google Chrome", "Visual Studio Code", "카카오톡", "Pokémon", "Notes"]
        let apps = names.map { PaletteApplications.App(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) }
        func found(_ query: String) -> [String] { PaletteApplications.matching(query, in: apps).map(\.name) }
        XCTAssertEqual(found("chrome"), ["Google Chrome"], "a word of the name")
        XCTAssertEqual(found("STUDIO c"), ["Visual Studio Code"], "across words")
        XCTAssertEqual(found("vsc"), ["Visual Studio Code"], "initials")
        XCTAssertEqual(found("otes"), ["Notes"], "inside a word")
        XCTAssertEqual(found("카카오"), ["카카오톡"])
        XCTAssertEqual(found("pokemon"), ["Pokémon"])
        XCTAssertEqual(found("xyz"), [])
    }
}
