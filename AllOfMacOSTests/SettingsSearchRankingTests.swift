import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class SettingsSearchRankingTests: XCTestCase {
    func testSettingsGroupsGiveEveryPaneOneDestination() {
        let categories = SettingsPaneGroup.allCases.flatMap(\.categories)
        XCTAssertEqual(categories.count, SettingsCategory.allCases.count)
        XCTAssertEqual(Set(categories), Set(SettingsCategory.allCases))
    }

    func testBackForwardAndABranchKeepOnlyReachablePanes() {
        var history = SettingsPaneHistory(.menuBar)
        XCTAssertEqual(history.back(), .menuBar)
        history.visit(.capture)
        history.visit(.clipboard)
        XCTAssertEqual(history.back(), .capture)
        history.visit(.capture)
        XCTAssertEqual(history.forward(), .clipboard)
        XCTAssertEqual(history.back(), .capture)
        history.visit(.shortcuts)
        XCTAssertEqual(history.forward(), .shortcuts)
        XCTAssertEqual(history.back(), .capture)
        XCTAssertEqual(history.back(), .menuBar)
        for _ in 0..<25 { history.visit(.general); history.visit(.windows) }
        XCTAssertEqual(history.previous.count, 32)
    }

    private func row(_ id: String, _ category: SettingsCategory, _ title: String,
                     subtitle: String = "", keywords: [String] = [], group: String? = nil) -> SettingItem {
        SettingItem(id: id, category: category, title: title, subtitle: subtitle,
                    keywords: keywords, content: AnyView(EmptyView()), group: group)
    }

    func testRankIsGlobalAndStableEvenWhenAPaneReappears() {
        let index = SettingsSearch.Index([
            row("body", .general, "Appearance", subtitle: "Enable the launcher"),
            row("keyword", .general, "Theme", keywords: ["launcher"]),
            row("first", .shortcuts, "Launcher shortcut"),
            row("second", .general, "Launcher theme"),
            row("phrase", .input, "Use the launcher"),
            row("exact", .general, "Launcher"),
            row("path", .input, "Layout", group: "Launcher")
        ])
        let sections = index.sections(query: "  LAUNCHER ", category: .ai)
        XCTAssertEqual(sections.flatMap(\.items).map(\.id),
                       ["exact", "first", "second", "phrase", "keyword", "path", "body"])
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count)
        XCTAssertEqual(index.sections(query: " ", category: .general).flatMap(\.items).map(\.id),
                       ["body", "keyword", "second", "exact"])
    }

    func testMatchRequiresEveryTermAndOnlyAdjacentEqualPathsGroup() {
        let index = SettingsSearch.Index([
            row("a", .menuBar, "Audio", keywords: ["CPU", "RAM"], group: "A"),
            row("b", .menuBar, "Battery", keywords: ["CPU", "RAM"], group: "A"),
            row("c", .menuBar, "Clocks", keywords: ["CPU", "RAM"], group: "B"),
            row("d", .menuBar, "Disk", keywords: ["CPU"], group: "A")
        ])
        for query in ["메뉴 막대 CPU + RAM", "메뉴바 cpu/ram", "menu bar CPU,RAM"] {
            let sections = index.sections(query: query, category: .general)
            XCTAssertEqual(sections.map { $0.items.map(\.id) }, [["a", "b"], ["c"]], query)
        }
        for query in ["+/ ,", "CPU unknown", "없는항목"] {
            XCTAssertTrue(index.sections(query: query, category: .menuBar).isEmpty, query)
        }
    }

    func testKeyboardRevealNeverRunsAnInlineActionOrInterruptsComposition() {
        typealias Navigation = SettingsSearchNavigation
        for code: UInt16 in [36, 76, 125, 126] {
            XCTAssertNil(Navigation.action(keyCode: code, modifiers: [], isRepeat: false, composing: true))
            for flags: NSEvent.ModifierFlags in [.shift, .option, .command, .control] {
                XCTAssertNil(Navigation.action(keyCode: code, modifiers: flags, isRepeat: false, composing: false))
            }
        }
        XCTAssertEqual(Navigation.action(keyCode: 36, modifiers: [], isRepeat: false, composing: false), .reveal)
        XCTAssertNil(Navigation.action(keyCode: 36, modifiers: [], isRepeat: true, composing: false))
        XCTAssertNil(Navigation.action(keyCode: 48, modifiers: [], isRepeat: false, composing: false))
        XCTAssertEqual(Navigation.action(keyCode: 125, modifiers: [.function, .numericPad], isRepeat: true,
                                         composing: false), .move(1))
        XCTAssertEqual(Navigation.action(keyCode: 126, modifiers: [], isRepeat: false, composing: false), .move(-1))
    }

    func testSelectionReturnsToTheOpenedRowOnlyForTheSameQuery() {
        typealias Navigation = SettingsSearchNavigation
        let selection = Navigation.Selection(query: "캡처", id: "b")
        let hits = [row("a", .capture, "Capture"), row("b", .shortcuts, "Capture shortcuts")]
        XCTAssertEqual(Navigation.row(in: hits, selected: selection.rowID(for: "캡처"))?.id, "b")
        XCTAssertEqual(Navigation.row(in: hits, selected: selection.rowID(for: "캡처 단축키"))?.id, "a")
        XCTAssertEqual(Navigation.row(in: hits, selected: nil, step: 1)?.id, "b")
        XCTAssertEqual(Navigation.row(in: hits, selected: "b", step: 1)?.id, "b")
        XCTAssertEqual(Navigation.row(in: hits, selected: "a", step: -1)?.id, "a")
        XCTAssertEqual(Navigation.row(in: hits, selected: "gone")?.id, "a")
        XCTAssertNil(Navigation.row(in: [], selected: "b"))
    }
}
