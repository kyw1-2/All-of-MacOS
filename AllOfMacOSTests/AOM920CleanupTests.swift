@testable import AllOfMacOS
import XCTest
@testable import AOMCore

final class AOM920CleanupTests: XCTestCase {
    func testSharedGroupsAreNeitherOwnedNorOrphaned() throws {
        let fm = FileManager.default
        let library = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: library) }
        let names = ["Preferences/com.vendor.Editor.plist", "Preferences/com.vendor.EditorPro.plist",
                     "Preferences/com.vendor.Editor.beta.plist", "Preferences/com.vendor.Reader.plist",
                     "Application Scripts/group.com.vendor.Editor", "Application Scripts/AB12345678.com.vendor.Editor",
                     "Group Containers/group.com.vendor.Editor", "Group Containers/AB12345678.com.vendor.Editor"]
        for name in names {
            let url = library.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let installed = Set(["com.vendor.EditorPro", "com.vendor.Editor.beta", "com.vendor.Reader"])
        let scan = CleanupTools.leftoverScan(bundleID: "com.vendor.Editor", appName: "Editor", library: library,
                                             installedPath: { installed.contains($0) ? "/Applications/Other.app" : nil })
        XCTAssertEqual(scan.matches.filter { $0.kind == .bundleID }.map(\.candidate.url.lastPathComponent), ["com.vendor.Editor.plist"])
        XCTAssertEqual(scan.matches.filter { $0.kind == .name }.count, 4)
        let old = CleanupTools.orphanedFiles(library: library, now: Date().addingTimeInterval(10 * 86400), installed: installed.contains)
        XCTAssertEqual(old.map(\.url.lastPathComponent), ["com.vendor.Editor.plist"])
    }
}

extension AOM920CleanupTests {
    func testEmptyTrashRefusesLinkedRootAndOnlyUnlinksNestedLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents")
        let trash = root.appendingPathComponent("Trash")
        let note = documents.appendingPathComponent("자료")
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        try Data([1]).write(to: note)
        try fm.createSymbolicLink(at: trash, withDestinationURL: documents)
        let service = MacMagicSystemToolService.shared
        do {
            _ = try await service.forceEmptyTrash(at: trash)
            XCTFail("Followed a link at the Trash root")
        } catch SystemToolError.trashNotReadable {}
        XCTAssertEqual(try Data(contentsOf: note), Data([1]))
        try fm.removeItem(at: trash)
        let nested = trash.appendingPathComponent("sub")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: nested.appendingPathComponent("alias"), withDestinationURL: documents)
        let result = try await service.forceEmptyTrash(at: trash)
        XCTAssertEqual(result.deleted, 1)
        XCTAssertEqual(try Data(contentsOf: note), Data([1]))
    }
}

extension AOM920CleanupTests {
    func testInstalledSiblingOutsideCommonDomainListIsProtected() {
        XCTAssertTrue(CleanupTools.belongsToAnotherApp("studio.vendor.Editor.beta.plist", than: "studio.vendor.Editor") {
            $0 == "studio.vendor.Editor.beta" ? "/Applications/Beta.app" : nil
        })
    }
}
