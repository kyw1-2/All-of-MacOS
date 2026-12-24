import AOMCore
import Carbon
import XCTest
@testable import AllOfMacOS

/// 9.4: right ⌘ and a letter.
final class AppKeysTests: XCTestCase {
    private let right: UInt64 = 0x100010, left: UInt64 = 0x100008

    func testLettersOfNames() {
        for (name, letter) in [("Safari", "S"), ("카카오톡", "Z"), ("한글", "G"), ("메모", "A"), ("Écran", "E"), ("1Password", "P"), ("iTerm", "I"),
                               ("카톡".decomposedStringWithCanonicalMapping, "Z")] {
            XCTAssertEqual(AppKeys.letter(for: name), Character(letter), name)
        }
        XCTAssertNil(AppKeys.letter(for: "123"))
        XCTAssertNil(AppKeys.letter(for: "微信"))
        XCTAssertEqual(AppKeys.codes.count, 26)
        XCTAssertEqual(AppKeys.codes["S"].map(Int.init), kVK_ANSI_S)
        XCTAssertEqual(AppKeys.codes["K"].map(Int.init), kVK_ANSI_K)
    }

    func testTheTable() {
        let apps = [AppKeys.App(bundleID: "kakao", names: ["카카오톡", "KakaoTalk"]), .init(bundleID: "safari", names: ["Safari", "Safari"]),
                    .init(bundleID: "slack", names: ["Slack"])]
        XCTAssertEqual(AppKeys.table(running: apps, fixed: [:], byName: true), ["Z": ["kakao"], "K": ["kakao"], "S": ["safari", "slack"]])
        XCTAssertEqual(AppKeys.table(running: apps, fixed: ["S": "slack"], byName: true)["S"], ["slack"], "the one given by hand has it alone")
        XCTAssertEqual(AppKeys.table(running: apps, fixed: ["S": "slack"], byName: false), ["S": ["slack"]])
    }

    func testWhatALetterDoes() {
        XCTAssertEqual(AppKeys.step(["a", "b"], front: "x", recent: ["x", "b", "a"]), .open("b"), "the one used last")
        XCTAssertEqual(AppKeys.step(["a", "b"], front: "b", recent: ["b"]), .open("a"))
        XCTAssertEqual(AppKeys.step(["a"], front: "a", recent: []), .hide("a"))
        XCTAssertEqual(AppKeys.step(["a"], front: nil, recent: []), .open("a"))
        XCTAssertNil(AppKeys.step([], front: nil, recent: []))
    }

    func testOnlyTheRightKeyAloneCounts() {
        XCTAssertTrue(AppKeysModifier.rightCommand.isHeldAlone(right))
        XCTAssertFalse(AppKeysModifier.rightCommand.isHeldAlone(left))
        XCTAssertFalse(AppKeysModifier.rightCommand.isHeldAlone(right | left))
        XCTAssertFalse(AppKeysModifier.rightCommand.isHeldAlone(right | 0x20000), "⇧⌘S is Save As")
        XCTAssertTrue(AppKeysModifier.rightCommand.isHeldAlone(right | 0x10000), "with Caps Lock on")
        XCTAssertTrue(AppKeysModifier.rightOption.isHeldAlone(0x80040))
        XCTAssertFalse(AppKeysModifier.rightOption.isHeldAlone(0x80020))
    }

    private final class Desk {
        var pressed: [UInt16] = [], lists: [Bool] = [], timers: [() -> Void] = []
        lazy var tap: AppKeysTap = {
            let tap = AppKeysTap(.rightCommand, press: { [unowned self] in pressed.append($0) }, list: { [unowned self] in lists.append($0) })
            tap.codes.value = [1]
            tap.later = { [unowned self] _, work in timers.append(work) }
            return tap
        }()

        @discardableResult
        func send(_ type: CGEventType, _ code: CGKeyCode, _ flags: UInt64, isRepeat: Bool = false) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type != .keyUp)!
            event.type = type
            event.flags = CGEventFlags(rawValue: flags)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
            return tap.receive(type, event) != nil
        }
    }

    func testTheTapTakesOnlyLettersWithAnApp() {
        let desk = Desk()
        XCTAssertTrue(desk.send(.flagsChanged, 54, right))
        XCTAssertFalse(desk.send(.keyDown, 1, right))
        XCTAssertFalse(desk.send(.keyDown, 1, right, isRepeat: true))
        XCTAssertFalse(desk.send(.keyUp, 1, right))
        XCTAssertEqual(desk.pressed, [1])
        XCTAssertTrue(desk.send(.keyDown, 8, right), "⌘C has no app and stays Copy")
        XCTAssertTrue(desk.send(.keyUp, 8, right))
        XCTAssertTrue(desk.send(.keyDown, 1, left), "the left ⌘S saves")
        XCTAssertTrue(desk.send(.keyDown, 1, 0))
        XCTAssertEqual(desk.pressed, [1])
    }

    func testTheListComesOnlyForAKeyHeldByItself() {
        let desk = Desk()
        desk.send(.flagsChanged, 54, right)
        desk.timers.removeLast()()
        XCTAssertEqual(desk.lists, [true])
        desk.send(.flagsChanged, 54, 0)
        XCTAssertEqual(desk.lists, [true, false])
        desk.send(.flagsChanged, 54, right)
        desk.send(.keyDown, 8, right)
        desk.timers.removeLast()()
        XCTAssertEqual(desk.lists, [true, false], "a shortcut was meant")
        desk.send(.flagsChanged, 54, 0)
        desk.send(.flagsChanged, 54, right)
        let late = desk.timers.removeLast()
        desk.send(.flagsChanged, 54, 0)
        late()
        XCTAssertEqual(desk.lists, [true, false])
    }
}
