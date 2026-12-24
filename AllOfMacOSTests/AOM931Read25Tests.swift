import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 25: window placement, the title-bar snap, saved layouts and
/// the switcher. Pure parts only; no window, display or setting is touched.
@MainActor
final class AOM931Read25Tests: XCTestCase {
    private let free = CGRect(x: 200, y: 120, width: 800, height: 600)
    private let left = CGRect(x: 0, y: 25, width: 720, height: 875)
    private let bottomLeft = CGRect(x: 0, y: 462, width: 720, height: 438)

    /// Two swipes, then Undo: the window is back in the first place, still
    /// snapped, and its own frame is still the one from before both.
    func testAfterUndoAWindowIsStillSnappedInItsPlaceBefore() throws {
        let half = SwishSnap.Place(.leftHalf), quarter = SwishSnap.Place(.bottomLeft)
        var history = SwishSnapHistory()
        history.recordSnap(key: "w", from: free, to: left, place: half)
        history.recordSnap(key: "w", from: left, to: bottomLeft, place: quarter)
        XCTAssertNil(history.restoreFrame(key: "w", current: left), "what the history said before it was told")
        history.putBack(key: "w", to: left, place: half)
        XCTAssertEqual(history.place(key: "w", current: left), half)
        XCTAssertEqual(history.restoreFrame(key: "w", current: left), free)
        history.recordSnap(key: "w", from: left, to: bottomLeft, place: quarter)
        XCTAssertEqual(history.entries["w"]?.original, free, "the next swipe goes on from it")
        history.putBack(key: "gone", to: left, place: half)
        XCTAssertNil(history.entries["gone"])
    }

    /// Restore Window Size goes back to a size the person chose since, and
    /// keeps the first one for a window that was only placed or moved.
    func testANewSizeSinceTheLastPlacementIsTheOneToGoBackTo() {
        XCTAssertFalse(WindowManager.hasNewSize(left, original: free, placed: left), "snapped again from its place")
        XCTAssertFalse(WindowManager.hasNewSize(left.offsetBy(dx: 300, dy: 40), original: free, placed: left), "only moved")
        XCTAssertFalse(WindowManager.hasNewSize(free.offsetBy(dx: 90, dy: 9), original: free, placed: left), "Drag to unsnap gave its size back")
        XCTAssertTrue(WindowManager.hasNewSize(CGRect(x: 40, y: 60, width: 1000, height: 700), original: free, placed: left))
        XCTAssertFalse(WindowManager.hasNewSize(bottomLeft, original: free, placed: nil), "still being placed")
    }

    /// A look at a window's body holds round the pointer, not for a small
    /// window's title bar lying over the same body.
    func testALookAtABodyHoldsOnlyRoundThePointer() {
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let pointer = CGPoint(x: 600, y: 500)
        let place = SwishSnap.quietPlace(round: pointer, reach: 8, in: SwishSnap.belowPreFilterBand(of: window))
        XCTAssertTrue(place.contains(pointer))
        XCTAssertTrue(place.contains(CGPoint(x: 605, y: 496)))
        XCTAssertFalse(place.contains(CGPoint(x: 640, y: 300)))
        // Beside the band, the band itself stays out of it.
        let edge = CGPoint(x: 600, y: window.minY + SwishSnap.tabBarBand + 2)
        let low = SwishSnap.quietPlace(round: edge, reach: 8, in: SwishSnap.belowPreFilterBand(of: window))
        XCTAssertTrue(low.contains(edge))
        XCTAssertFalse(low.contains(CGPoint(x: 600, y: window.minY + SwishSnap.tabBarBand)))
        XCTAssertTrue(SwishSnap.quietPlace(round: pointer, reach: 8, in: .null).isNull)
    }

    /// Two windows with one identifier are told apart by their titles.
    func testWindowsWithOneIdentifierAreMatchedByTitle() {
        func window(_ title: String, _ identifier: String = "FinderWindow", app: String = "com.apple.finder") -> SavedWindowPlacement {
            SavedWindowPlacement(bundleID: app, title: title, identifier: identifier, displayID: "one",
                                 normalizedFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        }
        let open = [window("Downloads"), window("Documents"), window("Documents", "", app: "com.example.other")]
        XCTAssertEqual(SavedWindowPlacement.uniqueMatch(window("Documents"), in: open), 1)
        XCTAssertEqual(SavedWindowPlacement.uniqueMatch(window("Downloads"), in: open), 0)
        XCTAssertNil(SavedWindowPlacement.uniqueMatch(window("Pictures"), in: open), "neither of the two")
        XCTAssertEqual(SavedWindowPlacement.uniqueMatch(window("Pictures"), in: [open[0]]), 0, "one window: its title may have changed")
        XCTAssertNil(SavedWindowPlacement.uniqueMatch(window("Documents"), in: [open[1], open[1]]))
        XCTAssertNil(SavedWindowPlacement.uniqueMatch(window("Notes", ""), in: [window("Notes", ""), window("Notes", "")]))
    }

    /// The snap zone editor: a number past the edge goes to the edge, and a
    /// zone that can't be saved says what is wrong with it.
    func testAZonesNumbersStayOnTheScreen() {
        XCTAssertEqual(CustomSnapZone.fitted(0.6, isSize: false, beside: 0.5), 0.5)
        XCTAssertEqual(CustomSnapZone.fitted(0.3, isSize: false, beside: 0.5), 0.3)
        XCTAssertEqual(CustomSnapZone.fitted(0.9, isSize: true, beside: 0.5), 0.5)
        XCTAssertEqual(CustomSnapZone.fitted(0, isSize: true, beside: 0.5), 0.05)
        XCTAssertEqual(CustomSnapZone.fitted(.nan, isSize: false, beside: 0.5), 0)
        for place in stride(from: 0.0, through: 1, by: 0.01) {
            for size in stride(from: 0.0, through: 1, by: 0.07) {
                var zone = CustomSnapZone.Layout.leftHalf.zone()
                zone.targetX = CustomSnapZone.fitted(place, isSize: false, beside: zone.targetWidth)
                zone.targetWidth = CustomSnapZone.fitted(size, isSize: true, beside: zone.targetX)
                XCTAssertTrue(zone.isValid, "\(place) \(size)")
            }
        }
        var zone = CustomSnapZone.Layout.leftHalf.zone()
        XCTAssertNil(zone.editorProblem)
        zone.name = ""
        XCTAssertEqual(zone.editorProblem, "Give the zone a name.")
        zone.name = "Notes"
        zone.targetX = 0.9
        XCTAssertEqual(zone.editorProblem, "Keep the rectangles inside the screen and at least 5% wide and tall.")
    }

    /// Hidden Space lists the snapshots of the disk that was measured.
    func testSnapshotsAreListedForTheStartupDiskAsOne() throws {
        var asked: [String] = []
        let report = try XCTUnwrap(StorageHiddenSpace.read(volume: URL(fileURLWithPath: "/")) { volume in
            asked.append(volume)
            return "com.apple.TimeMachine.2026-12-20-101010.local"
        })
        XCTAssertEqual(asked, ["/"])
        XCTAssertEqual(report.snapshots.count, 1)
        XCTAssertTrue(report.snapshotsRead)
    }

    func testAnOutcomeCountsOneWindowAsOne() {
        XCTAssertEqual(WindowManager.windows(1), "1 window")
        XCTAssertEqual(WindowManager.windows(0), "0 windows")
        XCTAssertEqual(WindowManager.windows(5), "5 windows")
    }
}
