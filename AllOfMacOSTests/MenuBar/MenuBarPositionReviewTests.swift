import AppKit
import XCTest
@testable import AllOfMacOS

/// Synthetic screen rectangles and AX rows only. None of these tests moves
/// items, takes a screenshot, or relies on the CI runner's screen topology.
@MainActor
final class MenuBarPositionReviewTests: XCTestCase {
    private typealias Review = MenuBarPositionReview
    private let builtIn = Review.Screen(id: 1, name: "Built-in",
        geometry: .init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                        notch: CGRect(x: 640, y: 0, width: 160, height: 30)))

    private func icon(_ name: String, x: CGFloat, y: CGFloat = 0, section: MenuBarSection = .shown) -> MenuBarLayoutItem {
        let item = AOMMenuShelfItem(pid: 7, ownerBundleID: "test.\(name)", ownerName: name,
                                    title: name, axIdentifier: name, ordinal: 0,
                                    frame: CGRect(x: x, y: y, width: 24, height: 24))
        return MenuBarLayoutItem(item: item, section: section)
    }

    func testOnlyTheReportingDisplayGetsItsOwnNotchOverlap() {
        let top = MenuBarStripPolicy.axRect(CGRect(x: 0, y: 900, width: 1440, height: 1080), primaryHeight: 900)
        let studio = Review.Screen(id: 2, name: "Studio", geometry: .init(frame: top))
        let underNotch = icon("Music", x: 632)
        let external = icon("VPN", x: 632, y: -1080)
        let right = icon("Mail", x: 820)
        let result = Review(items: [external, right, underNotch], screens: [studio, builtIn])
        XCTAssertEqual(result.positions[underNotch.id], Review.Position(state: .notch, screen: builtIn))
        XCTAssertEqual(result.positions[external.id], Review.Position(state: .onDisplay, screen: studio))
        XCTAssertEqual(result.positions[right.id], Review.Position(state: .onDisplay, screen: builtIn))
        XCTAssertEqual(result.summary, "1 behind the notch")
        XCTAssertEqual(result.headline, "Some icons can’t be seen")
    }

    func testHiddenIconsAreNeverMistakenForOverflowAndEveryProblemHasAName() {
        let outside = icon("Music", x: -500)
        let edge = icon("VPN", x: 1430)
        let hidden = icon("News", x: -10000, section: .hidden)
        let always = icon("Mail", x: 700, section: .alwaysHidden)
        let result = Review(items: [outside, edge, hidden, always], screens: [builtIn])
        XCTAssertEqual(result.positions.count, 2)
        XCTAssertEqual(result.positions[outside.id]?.state, .outside)
        XCTAssertEqual(result.positions[edge.id]?.state, .edge)
        XCTAssertNil(result.positions[hidden.id])
        XCTAssertNil(result.positions[always.id])
        XCTAssertEqual(result.summary, "1 cut off at the edge, 1 off screen")
    }

    func testInvalidOrMissingGeometryNeverClaimsAnOverflow() {
        let frames: [CGRect?] = [nil, .zero, .infinite, CGRect(x: 5, y: 0, width: -2, height: 24),
                                 CGRect(x: CGFloat.nan, y: 0, width: 24, height: 24)]
        for frame in frames {
            XCTAssertEqual(Review.position(of: frame, on: [builtIn]).state, .missing)
        }
        XCTAssertEqual(Review.position(of: icon("VPN", x: 640).item.frame, on: []).state, .missing)
    }

    func testMirroredAndOverlappingCoordinatesNeverPickAnArbitraryScreen() {
        var mirrored = builtIn
        mirrored.mirrored = true
        let second = Review.Screen(id: 2, name: "Studio", geometry: .init(frame: builtIn.geometry.frame))
        let frame = icon("Music", x: 680).item.frame
        for displays in [[mirrored], [builtIn, second], [second, builtIn]] {
            let position = Review.position(of: frame, on: displays)
            XCTAssertEqual(position.state, .mirrored)
            XCTAssertNil(position.screen)
        }
    }

    func testStalePositionsDisappearWhileTheIncompleteAppReportSurvives() {
        let gaps = [AOMMenuShelfProbe.Gap(name: "Music", reason: .partial)]
        let result = Review(items: [icon("Music", x: 640)], screens: [builtIn], gaps: gaps)
        let stale = result.invalidated()
        XCTAssertTrue(stale.stale)
        XCTAssertTrue(stale.screens.isEmpty)
        XCTAssertTrue(stale.positions.isEmpty)
        XCTAssertEqual(stale.gaps, gaps)
        XCTAssertTrue(stale.summary.contains("Read Icons Again"))
    }

    func testAnUncheckedAppIsNotCalledEveryIconSeen() {
        let shown = icon("VPN", x: 820)
        XCTAssertEqual(Review(items: [shown], screens: [builtIn]).headline, "Every shown icon can be seen")
        let gaps = [AOMMenuShelfProbe.Gap(name: "Music", reason: .partial)]
        XCTAssertEqual(Review(items: [shown], screens: [builtIn], gaps: gaps).headline,
                       "Some icons weren’t checked")
    }

    func testAnUnvisitedAppIsNotCountedAsAPartialReadOrAnIcon() {
        let apps = ["Music", "Mail", "Weather"].enumerated().map { index, name in
            AOMMenuShelfApp(pid: pid_t(index + 1), bundleID: "test.\(name)", name: name)
        }
        let snapshot = AOMMenuShelfProbe.snapshot(apps: apps, deadline: 0, appLimit: 2)
        XCTAssertEqual(snapshot.gaps.map(\.name), ["Music", "Mail", "Weather"])
        XCTAssertEqual(snapshot.gaps.map(\.reason), [.deadline, .deadline, .limit])
        XCTAssertEqual(snapshot.gaps.count, snapshot.appsLeft)
        XCTAssertTrue(snapshot.items.isEmpty)
        XCTAssertEqual(snapshot.partialApps, 0)
    }

    private func menu(_ id: String, unique: Bool = true) -> AOMMenuShelfItem {
        AOMMenuShelfItem(pid: 9, ownerBundleID: "test.Extras", ownerName: "Extras", title: "B",
                         axIdentifier: id, ordinal: 1, siblings: 2, identifierIsUnique: unique, canShowMenu: true)
    }

    func testOpenMenuRefusesReorderedTwinsAndUnidentifiedIconsEvenWithTheSameCount() {
        typealias Live = AOMMenuShelfPolicy.Live
        for id in ["", " ", "shared"] {
            let reordered = [Live(identifier: id, title: "B"), Live(identifier: id, title: "A")]
            let twins = [Live(identifier: id, title: "B"), Live(identifier: id, title: "B")]
            for live in [reordered, twins] {
                XCTAssertNil(AOMMenuShelfPolicy.resolve(menu(id, unique: false), in: live, requireMenuID: true))
                XCTAssertNil(AOMMenuShelfPolicy.resolve(menu(id), in: live, requireMenuID: true))
            }
        }
        let missing = [Live(identifier: "A", title: "A"), Live(identifier: "", title: "B")]
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu(""), in: missing, requireMenuID: true))
    }

    func testOpenMenuRefusesEitherTruncatedScanAndAPrefixThatLooksUnique() {
        typealias Live = AOMMenuShelfPolicy.Live
        let pair = [Live(identifier: "one", title: "A"), Live(identifier: "two", title: "B")]
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("two", unique: false), in: pair, requireMenuID: true))
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("two"), in: pair, truncated: true, requireMenuID: true))
        let thirty = pair + (3...30).map { Live(identifier: "other-\($0)", title: "Other") }
        XCTAssertEqual(AOMMenuShelfPolicy.resolve(menu("two"), in: thirty, requireMenuID: true), 1)
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("two"), in: thirty + [pair[1]], requireMenuID: true))
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("two"), in: thirty + [pair[0]], requireMenuID: true))
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("two"), in: pair, truncated: true))
    }

    func testOpenMenuFollowsOnlyTheStableUniqueIdentifierAfterAReorder() {
        typealias Live = AOMMenuShelfPolicy.Live
        let changed = [Live(identifier: "two", title: "New reading"), Live(identifier: "one", title: "B")]
        XCTAssertEqual(AOMMenuShelfPolicy.resolve(menu("two"), in: changed, requireMenuID: true), 0)
        XCTAssertNil(AOMMenuShelfPolicy.resolve(menu("gone"), in: changed, requireMenuID: true))
        var noMenu = menu("two")
        noMenu.canShowMenu = false
        XCTAssertNil(AOMMenuShelfPolicy.resolve(noMenu, in: changed, requireMenuID: true))
    }

    func testAnOpenMenuRequestCannotBecomeAToggleAfterTheLiveActionChanges() {
        XCTAssertNil(AOMMenuShelfProbe.activationAction(expectedMenu: true, liveActions: ["AXPress"]))
        XCTAssertNil(AOMMenuShelfProbe.activationAction(expectedMenu: true, liveActions: []))
        XCTAssertEqual(AOMMenuShelfProbe.activationAction(expectedMenu: true, liveActions: ["AXPress", "AXShowMenu"]), "AXShowMenu")
        XCTAssertEqual(AOMMenuShelfProbe.activationAction(expectedMenu: false, liveActions: ["AXPress"]), "AXPress")
    }

    func testMapSearchAndVoiceOverDescribeOnlyKnownPositions() {
        let overlapping = icon("Music", x: 700)
        let other = icon("VPN", x: -100)
        let hidden = icon("Mail", x: -9000, section: .alwaysHidden)
        let items = [overlapping, other, hidden]
        let lanes = MenuBarLayoutPolicy.lanes(items)
        let review = Review(items: items, screens: [builtIn])
        for query in ["노치", "Music notch", "Built-in"] {
            XCTAssertEqual(MenuBarMapCursor.matches(query, in: lanes, review: review), [overlapping], query)
        }
        XCTAssertEqual(MenuBarMapCursor.matches("화면 밖", in: lanes, review: review), [other])
        XCTAssertEqual(MenuBarMapCursor.matches("항상 숨김", in: lanes, review: review), [hidden])
        XCTAssertTrue(MenuBarMapCursor.matches("notch", in: lanes, review: review.invalidated()).isEmpty)
        let label = MenuBarMap.accessibilityName(overlapping, in: lanes, review: review)
        XCTAssertTrue(label.contains("Built-in, Behind the notch"))
        XCTAssertFalse(MenuBarMap.accessibilityName(hidden, in: lanes, review: review).contains("last read"))
    }
}
