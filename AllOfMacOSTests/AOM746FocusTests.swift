import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46: "a blue border appears on everything I click". The ring is the
/// keyboard's: a click never draws one, a navigation key does.
@MainActor
final class AOM746FocusTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testAClickHidesTheRingAndANavigationKeyShowsIt() {
        XCTAssertEqual(AOMFocusVisibility.visibility(keyCode: nil, mouseDown: true), false)
        for key: UInt16 in [48, 123, 124, 125, 126, 115, 119, 116, 121] {
            XCTAssertEqual(AOMFocusVisibility.visibility(keyCode: key, mouseDown: false), true, "\(key)")
        }
        XCTAssertNil(AOMFocusVisibility.visibility(keyCode: 0, mouseDown: false), "typing leaves it as it is")
        XCTAssertNil(AOMFocusVisibility.visibility(keyCode: 36, mouseDown: false), "Return acts, it doesn't move focus")
    }

    func testLibraryFocusIsNotAnImplicitSelection() {
        let first = UUID(), second = UUID()
        XCTAssertNil(CaptureLibraryFocus.target(selected: nil, first: nil))
        XCTAssertNil(CaptureLibraryFocus.target(selected: second, first: nil))
        let initial = CaptureLibraryFocus.target(selected: nil, first: first)
        XCTAssertEqual(initial, .placeholder(first))
        let picked = CaptureLibraryFocus.target(selected: first, first: first)
        XCTAssertNotEqual(initial, picked, "the first arrow must reveal the item even if Tab already highlighted it")
        XCTAssertEqual(picked, .selected(first))
        XCTAssertEqual(CaptureLibraryFocus.target(selected: second, first: first)?.id, second)
    }

    func testKeyboardCueIsScopedToTheActualControl() throws {
        let capture = try source("AllOfMacOS/Views/CaptureStudioView.swift")
        let library = try XCTUnwrap(capture.components(separatedBy: "private var library: some View").dropFirst().first)
            .components(separatedBy: "private var libraryPage: some View")[0]
        XCTAssertTrue(library.contains("guard galleryFocused else { return nil }"))
        XCTAssertTrue(library.contains("AOMFocusVisibility.shared.keyboardDriven"))
        XCTAssertTrue(library.contains("proxy.scrollTo(target.id)"))
        XCTAssertEqual(capture.components(separatedBy: ".aomFocusRing(focus == .placeholder(entry.id)").count - 1, 2,
                       "both the list and the grid highlight the first item without selecting it")
        let rows = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Rows.swift")
        let field = try XCTUnwrap(rows.components(separatedBy: "func searchField(count: Int)").dropFirst().first)
            .components(separatedBy: "private var rootSearchControls")[0]
        XCTAssertTrue(field.contains(".aomFocusRing(isFieldFocused && !showsActions, radius: AOMRadius.control)"))
    }

    func testTheRingWaitsForTheKeyboard() throws {
        let kit = try source("AllOfMacOS/Views/AOMModuleKit.swift")
        XCTAssertTrue(kit.contains("modifier(AOMFocusRingModifier(isFocused: isFocused, radius: radius))"))
        let ring = try source("AllOfMacOS/Views/AOMFocusVisibility.swift")
        XCTAssertTrue(ring.contains("if isFocused && visibility.keyboardDriven {"))
        XCTAssertTrue(ring.contains("NSEvent.addLocalMonitorForEvents"), "AOM's own windows only")
    }

    func testNoCustomControlLeavesTheSystemRingOnAClick() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertFalse(audio.contains(".focusEffectDisabled(false)"))
        let chart = try source("AllOfMacOS/Views/StatisticsView.swift")
        XCTAssertTrue(chart.contains(".aomFocusRing(chartFocused, radius: AOMRadius.well)"))
        let overdrive = try source("AllOfMacOS/Views/Audio/AOMSoundSourceControlBoard.swift")
        XCTAssertTrue(overdrive.contains(".aomFocusRing(sliderFocused, radius: AOMRadius.control)"))
        let enumerator = FileManager.default.enumerator(at: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views"),
                                                        includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains(".textFieldStyle(.plain)\n") || text.contains(".textFieldStyle(.plain) "),
                           "\(url.lastPathComponent): a plain field in a rounded container draws a square ring")
        }
    }
}
