import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherCompositionTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Stamp = Palette.ComposedDestination
    private let korean = "com.apple.inputmethod.Korean.2SetKorean"

    func testOnlyPlainFinalHangulCanOpen() {
        func eligible(_ text: String, _ range: NSRange, flags: NSEvent.ModifierFlags = [],
                      repeated: Bool = false, source: String? = "com.apple.inputmethod.Korean.2SetKorean") -> Bool {
            AOMComposition.eligible(text: text, range: range, source: source, modifiers: flags, repeated: repeated)
        }
        let mark = NSRange(location: 1, length: 1)
        XCTAssertTrue(eligible("런처", mark))
        XCTAssertTrue(eligible("런ㅊ", mark, flags: .numericPad))
        for flags in [NSEvent.ModifierFlags.command, .control, .option, .shift, .function] {
            XCTAssertFalse(eligible("런처", mark, flags: flags))
        }
        XCTAssertFalse(eligible("런처", mark, repeated: true))
        XCTAssertFalse(eligible("런처", mark, source: nil))
        XCTAssertFalse(eligible("런처", mark, source: "com.apple.inputmethod.Kotoeri.Japanese"))
        XCTAssertFalse(eligible("런字", mark))
        XCTAssertFalse(eligible("런처", NSRange(location: 0, length: 2)))
        XCTAssertFalse(eligible("런처", NSRange(location: NSNotFound, length: 1)))
        XCTAssertFalse(eligible("런처", NSRange(location: 1, length: Int.max)))
        XCTAssertFalse(eligible("런처!", mark))
    }

    func testSameLiveAppOrPageOnly() throws {
        let source = PaletteResultsCache.Key(query: "런처", refresh: 1, generation: 2)
        let id = "app./Applications/Launcher.app"
        func row(_ id: String, _ section: Palette.Section = .applications, verb: String = "Open",
                 optIn: Bool = true, destructive: Bool = false) -> Palette.PaletteItem {
            Palette.PaletteItem(id: id, title: "Launcher", subtitle: "", icon: "app", section: section,
                                primary: Palette.PaletteAction(title: verb, isDestructive: destructive,
                                                               opensOnHangulCommit: optIn) {})
        }
        func stamp(_ item: Palette.PaletteItem?, key: PaletteResultsCache.Key? = nil,
                   build: Int = 2, selection: String? = nil, text: String = "런처") -> Stamp? {
            Stamp(item, source: key ?? source, build: build, selectedID: selection, text: text)
        }
        let app = row(id)
        let expected = try XCTUnwrap(stamp(app))
        XCTAssertEqual(expected, stamp(app))
        XCTAssertNotNil(stamp(row("go.settings", .navigation)))
        XCTAssertNil(stamp(row(id, optIn: false)), "same title and id do not grant permission")
        XCTAssertNil(stamp(row(id, destructive: true)))
        XCTAssertNil(stamp(nil))
        XCTAssertNil(stamp(app, selection: "vanished"), "no fallback to the next result")
        XCTAssertNil(stamp(app, text: "런처2"))
        var disabled = app
        disabled.isDimmed = true
        XCTAssertNil(stamp(disabled))
        var pushed = source
        pushed.route = "ai"
        XCTAssertNil(stamp(app, key: pushed))
        for id in ["fallback.ai", "scripts.run", "system.screen.killApps", "clipboard.paste", "favorites.move"] {
            XCTAssertNil(stamp(row(id, .commands)))
        }
        XCTAssertNotEqual(expected, stamp(row("app./Other.app")))
        XCTAssertNotEqual(expected, stamp(row(id, verb: "Quit")))
        XCTAssertNotEqual(expected, stamp(app, build: 3), "even if a rerank restored the same result")
        XCTAssertNotEqual(expected, stamp(app, key: .init(query: "런처", refresh: 1, generation: 3)))
    }

    // Exercise AppKit's actual marked range, without changing the user's input
    // source, posting a key, opening an application or creating a key window.
    private func field() -> NSTextView {
        _ = NSApplication.shared
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        editor.isFieldEditor = true
        editor.string = "런"
        editor.setMarkedText("처", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: 1, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "런처")
        return editor
    }

    private func enter(_ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                      timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                                      charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    }

    func testNativeCommitBeforeExactlyOneActionAndOrdinaryReturnPassesThrough() throws {
        let editor = field()
        let gate = AOMComposition()
        var steps = [String]()
        gate.sendReturn(try enter(), editor: editor, source: { korean }, ownsQuery: { true }, prepare: { text in
            steps.append(text)
            return { steps.append("open") }
        }, native: {
            editor.unmarkText()
            XCTAssertTrue(gate.deliveringMarkedReturn, "SwiftUI cannot run a second action after commit")
            steps.append("native")
        })
        XCTAssertEqual(steps, ["런처", "native", "open"])
        XCTAssertFalse(gate.deliveringMarkedReturn)
        gate.sendReturn(try enter(), editor: editor, source: { korean }, ownsQuery: { true },
                        prepare: { _ in XCTFail("unmarked"); return nil }, native: {
            XCTAssertFalse(gate.deliveringMarkedReturn)
            steps.append("ordinary")
        })
        XCTAssertEqual(steps.last, "ordinary")
    }

    func testHanjaAndCancellationNeverRun() throws {
        enum TestCase: CaseIterable { case hanja, stillMarked, changedText, lostFocus, focusABA, dismissed, interveningKey, differentSource }
        for test in TestCase.allCases {
            let editor = field()
            let gate = AOMComposition()
            var active = true
            var source = korean
            var nativeCount = 0
            let prepare: AOMComposition.Prepare = { _ in { XCTFail("unexpected action: \(test)") } }
            if test == .hanja {
                gate.sendReturn(try enter(.option), editor: editor, source: { source }, ownsQuery: { true },
                                prepare: prepare, native: {})
            }
            gate.sendReturn(try enter(), editor: editor, source: { source }, ownsQuery: { active },
                            prepare: prepare, native: {
                nativeCount += 1
                if test == .stillMarked { return }
                editor.unmarkText()
                switch test {
                case .changedText: editor.string = "런처2"
                case .lostFocus: active = false
                case .focusABA: active = false; gate.cancel(); active = true
                case .dismissed: gate.cancel()
                case .interveningKey: gate.otherKey(marked: false)
                case .differentSource: source = "com.apple.keylayout.ABC"
                case .hanja, .stillMarked: break
                }
            })
            XCTAssertEqual(nativeCount, 1)
            XCTAssertFalse(gate.deliveringMarkedReturn)
        }
    }
}
