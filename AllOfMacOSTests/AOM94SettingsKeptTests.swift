@testable import AllOfMacOS
import XCTest

/// 9.4: every setting of the everyday helpers is in a backup, or is left out of
/// it for a reason that is written down.
final class AOM94SettingsKeptTests: XCTestCase {
    func testEachSettingIsInOneOfTheTwoLists() throws {
        let services = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS/Services")
        var found: Set<String> = []
        for folder in ["Extras", "Agents", "Utilities"] {
            let files = try FileManager.default.contentsOfDirectory(at: services.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "swift" {
                for match in try String(contentsOf: file, encoding: .utf8).matches(of: #/"(AOM[A-Z][A-Za-z0-9.]*)"/#) { found.insert(String(match.1)) }
            }
        }
        found = found.filter { !$0.hasSuffix("DidChange") }
        XCTAssertTrue(found.isSuperset(of: ["AOMWindowGrab.raises", "AOMFinderCut.returnOpens", "AOMAgentLimits.alerts"]))
        for key in found.union(AOMExtra.allCases.map(\.key)).sorted() {
            XCTAssertNotEqual(PresetManager.isBackedUpSetting(key), PresetManager.settingsNotBackedUp[key] != nil, "\(key) is in neither list, or in both")
        }
    }

    /// 9.16: these were set in Settings or on a page, and no backup had them.
    func testChoicesOnThePagesAreKept() {
        for key in ["AOMKeyboardDoublePressMs", "AOMFreeTimesStart", "AOMFreeTimesEnd", "AOMAnnotationSmartGuides", "AOMTodayHidePreviews"] {
            XCTAssertTrue(PresetManager.isBackedUpSetting(key), key)
        }
    }

    func testRemovedHelpersStayDormantAcrossResetAndRestore() {
        let retired = [
            "serverWatch",
            "musicGuard",
            "holdToQuit",
            "lastWindowQuit",
            "dockHide",
            "dockPreviews",
        ]
        for name in retired {
            XCTAssertNil(AOMExtra(rawValue: name))
            for key in ["AOMExtra." + name, "AOM" + name.prefix(1).uppercased() + name.dropFirst() + ".option"] {
                XCTAssertFalse(PreferenceResetRegistry.resets(key), key)
                XCTAssertFalse(PresetManager.isBackedUpSetting(key), key)
            }
        }
    }

    /// A reset leaves what AOM still has to put back.
    func testAResetKeepsWhatIsOwed() {
        for key in [BuiltInDisplayOff.owedKey, DuckMusic.owedKey, "AOMStashedWindows", "AOMQuickTimers"] {
            XCTAssertNotNil(PreferenceResetRegistry.preservationReason(for: key), key)
        }
        XCTAssertTrue(PreferenceResetRegistry.resets(AOMExtra.windowGrab.key))
    }
}
