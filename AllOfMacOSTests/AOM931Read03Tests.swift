import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, the line-by-line read of the system tools: battery care, clean-up,
/// Keep Awake, the network and the Mac's own settings. What each fix promises,
/// where it can be asked without the Mac's hardware.
final class AOM931Read03Tests: XCTestCase {
    // MARK: Battery

    func testAHoldSaysWhatItDoesFromHere() {
        func line(_ limit: Int, _ percent: Int, _ onAdapter: Bool) -> String {
            HardwareCareModel.holdLine(limit: limit, percent: percent, onAdapter: onAdapter)
        }
        XCTAssertTrue(line(85, 85, true).hasPrefix("Holding at 85%"))
        XCTAssertTrue(line(85, 82, true).hasPrefix("Charges to 85%"), "it still charges three percent")
        XCTAssertTrue(line(80, 60, true).hasPrefix("Charges to 80%"))
        XCTAssertFalse(line(85, 85, false).contains("rests"), "on battery nothing rests")
    }

    // MARK: Clean-up

    /// "com.foo.app" is uninstalled while "com.foo.app.beta" stays.
    func testAnUninstallLeavesTheDataOfAnAppWithALongerID() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read03-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: library) }
        let preferences = library.appendingPathComponent("Preferences"), caches = library.appendingPathComponent("Caches")
        for folder in [preferences, caches] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let own = ["com.foo.app.plist", "com.foo.app.helper.plist", "com.foo.app.gone.plist", "com.foo.app.trashed.plist"]
        for name in own + ["com.foo.app.beta.plist", "com.foo.app.beta.updater.plist"] {
            try Data([1]).write(to: preferences.appendingPathComponent(name))
        }
        try Data([1]).write(to: caches.appendingPathComponent("com.foo.app.beta"))
        let installed = ["com.foo.app": "/Applications/Foo.app", "com.foo.app.beta": "/Applications/Foo Beta.app",
                         "com.foo.app.helper": "/Applications/Foo.app/Contents/Library/LoginItems/Helper.app",
                         "com.foo.app.trashed": "/Users/me/.Trash/Foo Old.app"]
        let scan = CleanupTools.leftoverScan(bundleID: "com.foo.app", appName: "Foo", library: library, installedPath: { installed[$0] })
        XCTAssertEqual(Set(scan.matches.map(\.candidate.url.lastPathComponent)), Set(own))
        // The other way round nothing is held back.
        let beta = CleanupTools.leftoverScan(bundleID: "com.foo.app.beta", appName: "Foo Beta", library: library, installedPath: { installed[$0] })
        XCTAssertEqual(beta.matches.count, 3)
    }

    func testAnAgentOnADiskThatIsNotConnectedIsNoLeftover() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read03-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func isMissing(_ program: String) throws -> Bool {
            let plist = folder.appendingPathComponent("com.foo.agent.plist")
            try PropertyListSerialization.data(fromPropertyList: ["Program": program], format: .xml, options: 0).write(to: plist)
            return CleanupTools.launchAgentProgramIsMissing(plist)
        }
        XCTAssertFalse(try isMissing("/Volumes/No Such Disk \(UUID().uuidString)/tool"))
        XCTAssertTrue(try isMissing("/Applications/No Such App \(UUID().uuidString).app/Contents/MacOS/tool"))
    }

    /// Only a folder of its own, never the Trash.
    func testFindersNotesAreNotCountedAsAnItem() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read03-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notes = folder.appendingPathComponent(".DS_Store")
        try Data([1]).write(to: notes)
        let empty = try await MacMagicSystemToolService.shared.forceEmptyTrash(at: folder)
        XCTAssertEqual(empty.summary, "Trash was already empty")
        XCTAssertFalse(FileManager.default.fileExists(atPath: notes.path))
        try Data([1]).write(to: notes)
        try Data([1]).write(to: folder.appendingPathComponent("a.txt"))
        let one = try await MacMagicSystemToolService.shared.forceEmptyTrash(at: folder)
        XCTAssertEqual(one.deleted, 1)
    }

    // MARK: Processes and the network

    /// A megabyte for a program that reads none of it: the write fails, and
    /// AOM goes on (it raised SIGPIPE, which ends the process).
    func testAChildThatReadsNothingDoesNotEndAOM() {
        let result = AOMProcessRunner.run("/usr/bin/true", [], timeout: 20, input: Data(count: 1 << 20))
        XCTAssertTrue(result.succeeded)
    }

    func testNoTrafficIsAFigure() {
        XCTAssertEqual(NetworkThroughput.format(0), "0 KB/s")
        XCTAssertEqual(NetworkThroughput.format(-3), "0 KB/s")
        XCTAssertTrue(NetworkThroughput.format(2_048).hasSuffix("/s"))
        XCTAssertNotEqual(NetworkThroughput.format(2_048), "0 KB/s")
    }

    func testAConnectionAServerDroppedIsNotCalledOffline() {
        XCTAssertEqual(ConnectFailureReason.classify(URLError(.notConnectedToInternet)), .offline)
        XCTAssertNotEqual(ConnectFailureReason.classify(URLError(.networkConnectionLost)), .offline)
        XCTAssertFalse(ConnectFailureReason.describe(URLError(.networkConnectionLost)).contains("offline"))
    }

    func testAnEmptyListOfConnectionsSaysWhy() {
        XCTAssertNil(ConnectionMap.emptyLine(filter: "", hasRows: true, foundNone: false))
        XCTAssertEqual(ConnectionMap.emptyLine(filter: "443", hasRows: true, foundNone: false), "No app, address or port matches “443”")
        XCTAssertEqual(ConnectionMap.emptyLine(filter: "443", hasRows: false, foundNone: false), "Reading…")
        XCTAssertEqual(ConnectionMap.emptyLine(filter: "", hasRows: false, foundNone: true), "No open connections")
    }

    // MARK: Keep Awake

    /// A rule ends it without telling the display rule that a person did.
    @MainActor
    func testARuleEndsASessionAndGivesTheAssertionBack() {
        let service = KeepAwakeService()
        service.blockedByLowPower = { false }
        service.blockedBatteryPercent = { nil }
        var released: [UInt32] = []
        service.createAssertion = { minutes, display in .init(id: 9, minutes: minutes, keepDisplay: display, endsAt: nil) }
        service.releaseAssertion = { released.append($0) }
        service.end(byRule: "Low Power Mode is on")
        XCTAssertTrue(released.isEmpty, "nothing was on")
        XCTAssertTrue(service.start(minutes: 90, keepDisplay: false))
        service.end(byRule: "Low Power Mode is on")
        XCTAssertEqual(released, [9])
        XCTAssertFalse(service.hasAssertion)
    }
}
