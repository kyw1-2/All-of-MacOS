import XCTest
@testable import AllOfMacOS

@MainActor
final class CompactToolClarityTests: XCTestCase {
    func testManualShelfIsAvailableUntilTheModuleItselfIsOff() {
        for helper in [false, true] {
            for gestures in [false, true] {
                XCTAssertEqual(FilesPage.headerState(moduleOn: false, dialogHelper: helper, shelfGestures: gestures).title,
                               "Files is off")
                let active = FilesPage.headerState(moduleOn: true, dialogHelper: helper, shelfGestures: gestures)
                XCTAssertEqual(active.title, helper || gestures ? "Files is on" : "Drop Shelf is ready")
                if !helper && !gestures {
                    XCTAssertTrue(active.subtitle.contains("gestures"))
                    XCTAssertTrue(active.subtitle.contains("Open and Save"))
                }
            }
        }
    }

    func testSystemLaneNamesIdentifyFunctionsNotTheHostingProcess() {
        for (index, name) in ["Battery", "Sound", "Control Center", "Clock"].enumerated() {
            let item = AOMMenuShelfItem(pid: 7, ownerBundleID: "com.apple.MenuBarAgent", ownerName: "MenuBarAgent",
                                        title: "", axIdentifier: "test.aom.layout.\(index)", ordinal: index,
                                        axDescription: name)
            XCTAssertEqual(item.layoutLaneName, name)
            XCTAssertEqual(item.layoutOwnerName, "macOS")
        }
        let app = AOMMenuShelfItem(pid: 8, ownerBundleID: "com.example.sync", ownerName: "Sync",
                                   title: "Sync paused", axIdentifier: "", ordinal: 0)
        XCTAssertEqual(app.layoutLaneName, "Sync")
    }

    func testShortSidebarIdentifiesTheMasterSwitch() throws {
        let shell = try String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/MainShell.swift"),
                               encoding: .utf8)
        let short = try XCTUnwrap(shell.components(separatedBy: "if short {").dropFirst().first)
        let header = try XCTUnwrap(short.components(separatedBy: "AOMSidebarHeader(engineOn:").first)
        XCTAssertTrue(header.contains(#"Toggle("AOM", isOn:"#))
        XCTAssertTrue(header.contains("appState.toggleGlobalEnabled()"))
    }

    func testHistoryOnlyUsesTheExistingSavePanelWithoutSavingARecordingPoster() throws {
        let capture = try String(contentsOf: AOMSourceTree.repository
            .appendingPathComponent("AllOfMacOS/Views/CaptureStudioView.swift"), encoding: .utf8)
        XCTAssertTrue(capture.contains("if !entry.hasExternalCopy && entry.kind != .videoRecording {"))
        XCTAssertTrue(capture.contains(#"Button("Save As…") { CapturePreviewActions.saveAs(entry) }"#))
        let stage = try XCTUnwrap(capture.components(separatedBy: "private struct CaptureStage: View").dropFirst().first)
        XCTAssertTrue(stage.contains("saveHistoryImage(entry)"))
        XCTAssertTrue(capture.contains(".accessibilityActions { saveHistoryImage(entry) }"))
    }
}
