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
