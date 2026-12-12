import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOMIntegratedReviewTests: XCTestCase {
    func testScanCountsAreDisjoint() {
        let apps = (1...112).map {
            AOMMenuShelfApp(pid: Int32($0), bundleID: "mock.\($0)", name: "Mock")
        }
        // A zero deadline avoids all AX calls.
        let result = AOMMenuShelfProbe.snapshot(apps: apps, deadline: 0)
        XCTAssertEqual(result.overLimit, 22)
        XCTAssertEqual(result.notStarted, 90)
        XCTAssertEqual(result.partialApps, 0)
        XCTAssertEqual(result.appsLeft, 112)
        XCTAssertFalse(result.notice?.contains("didn't answer") ?? true)
    }

    func testEmptyScanAndPartialRead() {
        var result = AOMMenuShelfProbe.Snapshot()
        XCTAssertNil(result.notice)
        result.partialApps = 1
        XCTAssertEqual(result.appsLeft, 1)
        XCTAssertNotNil(result.notice)
    }

    func testFollowAndCustomPanelHaveDifferentSemantics() {
        let base = AOMStatusMenuStore.defaultPanelCommandIDs
        let workspace = ["qa.new", base[0], "qa.new"]
        XCTAssertEqual(AOMStatusMenuStore.resolvedIDs(custom: nil, workspace: workspace), base + ["qa.new"])
        XCTAssertEqual(AOMStatusMenuStore.resolvedIDs(custom: [], workspace: workspace), [])
        var draft = AOMStatusMenuLayout()
        XCTAssertEqual(draft.effectivePanelColumns, 4)
        draft.panel = ["qa.new"]
        draft.panelPerRow = 2
        XCTAssertEqual(draft.effectivePanelColumns, 2)
    }

    func testRestoreRespectsRevision() throws {
        let suite = "Test.AOM.Menu.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AOMStatusMenuStore(defaults: defaults)
        var custom = store.layout
        custom.menu = [.command("aom.window")]
        let initial = custom.revision
        XCTAssertEqual(store.save(custom, basedOn: initial), .saved)
        let reset = AOMStatusMenuLayout()
        XCTAssertEqual(store.save(reset, basedOn: initial), .conflict)
        XCTAssertNotNil(store.layout.menu)
        XCTAssertEqual(store.save(reset, basedOn: store.layout.revision), .saved)
        XCTAssertNil(store.layout.menu)
    }

    func testManualPasteRequiresTheSameCopy() {
        XCTAssertFalse(AOMMenuBarPanelClips.mayOfferManualPaste(.clipboardChanged, sameVersion: true))
        XCTAssertFalse(AOMMenuBarPanelClips.mayOfferManualPaste(.unavailable, sameVersion: false))
        XCTAssertTrue(AOMMenuBarPanelClips.mayOfferManualPaste(.activationTimedOut, sameVersion: true))
    }

    func testEditedItemsKeepExpiryAndSingleUse() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let now = Date()
        let store = ClipboardStore(directory: path, now: { now })
        await store.ready()
        let a = try XCTUnwrap(store.createTextItem("first"))
        let b = try XCTUnwrap(store.createTextItem("second"))
        store.setLifetime(.hour, entryIDs: [a.id])
        store.setLifetime(.pasteOnce, entryIDs: [b.id])
        store.editText(entryID: a.id, text: "updated first")
        store.editText(entryID: b.id, text: "updated second")
        await store.flush()
        let restored = ClipboardStore(directory: path, now: { now })
        await restored.ready()
        let first = try XCTUnwrap(restored.entries.first { $0.id == a.id })
        let second = try XCTUnwrap(restored.entries.first { $0.id == b.id })
        XCTAssertEqual(first.text, "updated first")
        XCTAssertEqual(try XCTUnwrap(first.expiresAt).timeIntervalSince(now), 3600, accuracy: 1)
        XCTAssertTrue(second.pastesOnce)
    }

    func testPreviewIsBoundedAndEven() {
        let wide = DisplayPreviewSize.fit(width: 3840, height: 2160)
        XCTAssertEqual(wide.width, 960)
        XCTAssertEqual(wide.height, 540)
        let portrait = DisplayPreviewSize.fit(width: 1079, height: 1920)
        XCTAssertEqual(portrait.height, 720)
        XCTAssertEqual(portrait.width % 2, 0)
        XCTAssertEqual(DisplayPreviewSize.fit(width: 0, height: 0).width, 2)
    }

    func testSharedCaptureChoicesCoverBothLegacyPickers() {
        XCTAssertEqual(CaptureHistoryChoices.capacities.map(\.value), [0, 20, 40, 100, 200, 250, 500])
        XCTAssertEqual(CaptureHistoryChoices.retention.map(\.value), [1, 3, 7, 14, 30, 90, 0])
    }

    func testLayoutCanVisitAllAppsWithinItsTimeBudget() {
        let apps = (1...112).map { AOMMenuShelfApp(pid: Int32($0), bundleID: "mock.\($0)", name: "Mock") }
        let result = AOMMenuShelfProbe.snapshot(apps: apps, deadline: 0, appLimit: apps.count)
        XCTAssertEqual(result.overLimit, 0)
        XCTAssertEqual(result.notStarted, apps.count)
        XCTAssertEqual(result.partialApps, 0)
    }

    func testLauncherKeepsTopEdgeAndDoesNotInterceptTheSpaceBelow() {
        let base = CGRect(x: 10, y: 20, width: 760, height: 500)
        let small = AOMLauncherController.fittingFrame(base, content: 380, maximum: 500)
        XCTAssertEqual(small.maxY, base.maxY)
        XCTAssertEqual(small.height, 380)
        XCTAssertEqual(AOMLauncherController.fittingFrame(small, content: 500, maximum: 500), base)
    }

    func testUnschedulingThePauseCannotResumeANewerOne() async {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = ClipboardStore(directory: path)
        await store.ready()
        store.pause(for: 60)
        XCTAssertEqual(store.pauseRemainingSeconds, 60)
        store.resume()
        store.pause()
        XCTAssertTrue(store.paused)
        XCTAssertEqual(store.pauseRemainingSeconds, 0)
        store.resume()
    }

    func testRateLabels() {
        XCTAssertEqual(DisplayModeOption.rateText(59.94), "59.94 Hz")
        XCTAssertEqual(DisplayModeOption.rateText(60), "60 Hz")
        XCTAssertEqual(DisplayModeOption.rateText(0), "Rate unavailable")
        XCTAssertEqual(DisplayModeOption.rateText(.nan), "Rate unavailable")
    }
}
