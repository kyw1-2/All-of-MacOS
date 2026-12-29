import XCTest
@testable import AOMCore

@MainActor
final class Scratchpad913PerformanceTests: XCTestCase {
    func testAnEditedFormulaOnlyEvaluatesNewExpressionsAndKeepsLineNumbers() {
        var cache = ScratchpadMath.AnswerCache(), calls = 0
        let lines = (0..<1_000).map { "\($0) + 1 =" }
        let initial = lines.joined(separator: "\n") + "\nnot math ="
        let changed = "\n" + lines.dropFirst().joined(separator: "\n") + "\n1200 + 1 =\nnot math ="
        func read(_ expression: String, _ locale: Locale) -> String? {
            calls += 1
            return AOMCalculator.evaluate(expression, locale: locale)?.display
        }
        XCTAssertEqual(cache.answers(in: initial, evaluate: read), ScratchpadMath.answers(in: initial))
        XCTAssertEqual(calls, 1_001)
        calls = 0
        XCTAssertEqual(cache.answers(in: changed, evaluate: read), ScratchpadMath.answers(in: changed))
        XCTAssertEqual(calls, 1, "the other 999 expressions and the invalid line are unchanged")
        let before = calls
        _ = cache.answers(in: changed, evaluate: read)
        XCTAssertEqual(calls, before, "no scan or evaluation on an unchanged render")
        print("PROBE scratchpad-1000 changed-line evaluations before=1001 after=\(before) equal=true")
    }

    func testLocaleChangesInvalidateAValueEvenWhenTextDoesNotChange() {
        var cache = ScratchpadMath.AnswerCache()
        let text = "1,000 + 2 ="
        XCTAssertEqual(cache.answers(in: text, locale: Locale(identifier: "en_US")).first?.answer, "1002")
        XCTAssertEqual(cache.answers(in: text, locale: Locale(identifier: "de_DE")).first?.answer, "3")
    }

    func testDisplayedNotesTrackEditsPinsRemovalsAndColorsWithoutChangingFileOrder() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ScratchpadStore(fileURL: folder.appendingPathComponent("test.json"))
        func check(_ file: StaticString = #filePath, _ line: UInt = #line) {
            XCTAssertEqual(store.ordered, ScratchpadStore.ordered(store.notes), file: file, line: line)
        }
        let a = store.add("a"), b = store.add("b"), c = store.add("c")
        check()
        store.update(a.id, text: "a will rise"); check()
        store.togglePin(b.id); check()
        store.update(a.id, text: "a stays below the pin"); check()
        store.setColor(c.id, "pink"); check()
        store.remove(b.id); check()
        XCTAssertEqual(store.notes.map(\.id), [a.id, c.id])
    }
}
