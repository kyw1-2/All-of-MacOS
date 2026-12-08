import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.40: the UI pass — one running-timer clock, Record Screen as Capture's
/// primary button, the menu bar panel's paused line and named surfaces, the
/// clipboard's By Meaning switch, and empty states that invite.
@MainActor
final class AOM740Tests: XCTestCase {
    private func view(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/\(path)"), encoding: .utf8)
    }

    func testTimeTrackingMigrationPreservesSiblingsAndConflictingDays() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let oldRoot = root.appendingPathComponent("All of MacOS")
        let legacy = oldRoot.appendingPathComponent("TimeTracking")
        let current = root.appendingPathComponent("AllOfMacOS/TimeTracking")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try fm.createDirectory(at: current, withIntermediateDirectories: true)
        let sibling = oldRoot.appendingPathComponent("keep.txt")
        try Data([1]).write(to: sibling)
        let oldDay = legacy.appendingPathComponent("2026-12-04.json")
        let newDay = current.appendingPathComponent(oldDay.lastPathComponent)
        try Data([2]).write(to: oldDay)
        try Data([3]).write(to: newDay)

        TimeTracker.migrateLegacyFolder(from: legacy, to: current)
        XCTAssertEqual(try Data(contentsOf: oldDay), Data([2]))
        XCTAssertEqual(try Data(contentsOf: newDay), Data([3]))
        try fm.removeItem(at: newDay)
        TimeTracker.migrateLegacyFolder(from: legacy, to: current)
        XCTAssertEqual(try Data(contentsOf: newDay), Data([2]))
        XCTAssertFalse(fm.fileExists(atPath: legacy.path))
        XCTAssertEqual(try Data(contentsOf: sibling), Data([1]))
    }

    func testEscapeDismissesTheFloatingCheatSheet() throws {
        _ = NSApplication.shared
        let panel = GestureHUD.shared.showCheatSheet(triggers: [], bundleID: "com.apple.Safari")
        defer { panel.orderOut(nil) }
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertEqual(panel.frame.size, NSSize(width: 680, height: 520))
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        panel.sendEvent(event)
        XCTAssertFalse(panel.isVisible)
    }

    func testOneClockPastAnHour() {
        XCTAssertEqual(AOMFormatters.clock(0), "00:00")
        XCTAssertEqual(AOMFormatters.clock(303), "05:03")
        XCTAssertEqual(AOMFormatters.clock(4_503), "1:15:03", "an hour read as 75:03 before 7.40")
        XCTAssertEqual(AOMFormatters.clock(-5), "00:00")
        XCTAssertEqual(AOMHomeView.elapsed(4_503), "1:15:03")
    }

    func testNoTimerFormatsItsOwnClock() throws {
        for path in ["Recording/ScreenRecordingService+Views.swift", "CaptureStudioView.swift", "HomeDashboardView.swift"] {
            XCTAssertFalse(try view(path).contains("\"%02d:%02d\""), path)
        }
        let bar = try view("Recording/ScreenRecordingService+Views.swift")
        XCTAssertFalse(bar.contains("Color.red"), "the recording bar uses AOMColor.recording")
    }

    func testRecordIsCapturesPrimaryButton() throws {
        let capture = try view("CaptureStudioView.swift")
        XCTAssertTrue(capture.contains("let primary = tool.id == \"record\" && !tool.disabled"))
        XCTAssertFalse(capture.contains("AOMRadius.control + 3, style"), "one named corner for the mode buttons")
    }

    func testMenuBarPanelNamesItsSurfaces() throws {
        let panel = try view("MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertNil(panel.range(of: #"Color\.primary\.opacity\(0\.\d+\), in:"#, options: .regularExpression),
                     "fills come from AOMMenuBarPanelStyle")
        XCTAssertNil(panel.range(of: #"cornerRadius: \d+, style"#, options: .regularExpression))
        XCTAssertTrue(panel.contains("if !isEngineRunning { pausedLine }"))
        XCTAssertFalse(panel.contains(".font(Font.caption)"), "a session's detail is at least 11 pt")
        XCTAssertEqual(AOMMenuBarPanelStyle.groupRadius, AOMRadius.card)
    }

    func testMeaningSwitchWritesThePrefixTheFieldReads() {
        XCTAssertEqual(ClipboardPanelState.togglingMeaning("meeting notes"), "~ meeting notes")
        XCTAssertEqual(ClipboardPanelState.togglingMeaning("~ meeting notes"), "meeting notes")
        XCTAssertEqual(ClipboardPanelState.togglingMeaning("의미: 회의록"), "회의록")
        XCTAssertEqual(ClipboardPanelState.togglingMeaning(""), "~ ")
        XCTAssertTrue(ClipboardPanelState.asksForMeaning("~ "))
        XCTAssertFalse(ClipboardPanelState.asksForMeaning("plain words"))
        XCTAssertEqual(ClipboardPanelState.meaningQuery(ClipboardPanelState.togglingMeaning("api key")), "api key")
    }

    /// 7.40 (UI pass 2): corners are named radii and continuous, as DESIGN.md asks.
    func testCornersAreNamedAndContinuous() throws {
        let root = AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views")
        let urls = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects ?? [])
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertFalse(urls.isEmpty)
        let literal = try NSRegularExpression(pattern: #"RoundedRectangle\(cornerRadius: (4|5|6|12|14)[,)]"#)
        let square = try NSRegularExpression(pattern: #"RoundedRectangle\(cornerRadius: [^,()]+\)"#)
        var found: [String] = []
        for url in urls where url.lastPathComponent != "AOMTokens.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let range = NSRange(location: 0, length: (text as NSString).length)
            if literal.firstMatch(in: text, range: range) != nil || square.firstMatch(in: text, range: range) != nil {
                found.append(url.lastPathComponent)
            }
        }
        XCTAssertEqual(found, [], "use AOMRadius and style: .continuous")
    }

    func testStatusLoadingAndSearchUseTheSharedPieces() throws {
        XCTAssertFalse(try view("QuickAccessDiagnostics.swift").contains("Color.green"))
        XCTAssertFalse(try view("Launcher/AOMLauncherAI.swift").contains("Color.green"))
        XCTAssertFalse(try view("Meetings/MeetingAlerts+Views.swift").contains(".foregroundStyle(.red)"))
        XCTAssertFalse(try view("Files/FilesPageSections.swift").contains("Text(\"…\")"), "loading is a spinner")
        XCTAssertFalse(try view("FolderRules/FolderRulesPanes.swift").contains("Text(\"…\")"), "loading is a spinner")
        XCTAssertTrue(try view("TriggerListPanel.swift").contains("ContentUnavailableView.search(text: gestureSearch)"))
        XCTAssertTrue(try view("SystemToolsStorageMap.swift").contains("struct StorageEmptyState"))
    }

    func testDeletingAShelfIsPreventedNotRefused() throws {
        let shelf = try view("Files/FilesShelfPanel.swift")
        XCTAssertFalse(shelf.contains("Delete “\\(active.name)”…"), "no ellipsis: nothing more is asked, Undo follows")
        XCTAssertTrue(shelf.contains(".disabled(store.shelves.count < 2)"))
    }

    func testEmptyListsInvite() throws {
        XCTAssertTrue(try view("Scratch/ScratchpadPanel.swift").contains("AOMEmptyState(\"No notes yet\""))
        XCTAssertTrue(try view("FloatingMenus/FloatingMenus+Views.swift").contains("AOMEmptyState(\"No menus yet\""))
    }

    // MARK: UI pass 3

    func testListsNameAppsNotBundleIdentifiers() throws {
        XCTAssertTrue(try view("Settings728Views.swift").contains("AOMAppDisplayName.name(bundleID)"))
        XCTAssertTrue(try view("WindowPinningCard.swift").contains("AOMAppDisplayName.name(bundle)"))
        XCTAssertTrue(try view("Workflow/WorkflowSupport+Views.swift").contains("trigger.appBundleID.map(AOMAppDisplayName.name)"))
        XCTAssertEqual(AOMAppDisplayName.name("invalid.aom.bundle.identifier"), "invalid.aom.bundle.identifier",
                       "an app that isn't installed keeps its identifier")
    }

    func testSheetsAnswerEscapeAndReturn() throws {
        let snap = try view("SnapEditors.swift")
        let save = try XCTUnwrap(snap.range(of: "Button(\"Save Changes\")"))
        let end = try XCTUnwrap(snap.range(of: ".disabled(", range: save.upperBound..<snap.endIndex))
        let saveButton = String(snap[save.lowerBound..<end.lowerBound])
        XCTAssertEqual(saveButton.components(separatedBy: ".buttonStyle(AOMPrimaryButtonStyle())").count - 1, 1)
        XCTAssertTrue(saveButton.contains(".keyboardShortcut(.defaultAction)"))
        XCTAssertEqual(snap.components(separatedBy: ".keyboardShortcut(.cancelAction)").count - 1, 2)
        XCTAssertTrue(try view("DrawingGestureEditor.swift").contains(".keyboardShortcut(.cancelAction)"))
        XCTAssertTrue(try view("AnnotationEditor.swift").contains(".keyboardShortcut(.cancelAction)"))
        XCTAssertTrue(try view("Workflow/WorkflowSupport+Views.swift").contains(".accessibilityLabel(\"Close\")"))
    }

    func testDeletingOnAServerAsksFirst() throws {
        let remote = try view("Files/RemoteFilesView.swift")
        XCTAssertTrue(remote.contains("Button(\"Delete…\", role: .destructive) { pendingDelete = model.pin(item) }"))
        XCTAssertTrue(remote.contains(".confirmationDialog("))
    }

    func testDoubleClickOnlyActionsHaveAnAccessibilityAction() throws {
        XCTAssertTrue(try view("Files/RemoteFilesView.swift").contains(".accessibilityAction(named: item.isFolder ? \"Open\" : \"Download\")"))
        XCTAssertTrue(try view("Files/FilesDualPaneView.swift").contains(".accessibilityAction(named: \"Open\")"))
        XCTAssertTrue(try view("ClipboardStudioView.swift").contains(".accessibilityAction(named: \"Copy\", onCopy)"))
    }

    func testSmallSentencesAndEmptySidesUseTheTokens() throws {
        let connections = try view("SystemTools/ConnectionsView.swift")
        XCTAssertFalse(connections.contains(".font(.caption"), "11 pt and up, from AOMFont")
        XCTAssertFalse(connections.contains(".foregroundStyle(.secondary)"))
        XCTAssertTrue(try view("Files/PDFCompareView.swift").contains("AOMEmptyState(\"No PDF on this side\""))
        XCTAssertTrue(try view("Workflow/WorkflowSupport+Views.swift").contains("AOMEmptyState(\"No triggers for"))
        XCTAssertTrue(try view("CaptureStudioView.swift").contains("Button(\"Discard\", role: .destructive)"))
    }
}
