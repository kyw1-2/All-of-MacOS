import AOMCore
import Carbon
import XCTest
@testable import AllOfMacOS

/// 9.4: the key that switches input sources at once.
@MainActor
final class QuickInputSwitchTests: XCTestCase {
    // MARK: The order of the keys

    func testKeysWaitForTheSwitchAndGoOnInOrder() {
        var queue = QuickInputSwitch<String>()
        XCTAssertFalse(queue.holds("a"), "nothing is held without a switch")
        XCTAssertEqual(queue.press(), 1)
        XCTAssertTrue(queue.holds("d"))
        XCTAssertTrue(queue.holds("k"))
        XCTAssertEqual(queue.drain().keys, [], "not before the source has changed")
        XCTAssertTrue(queue.settled(1))
        // Typed after the change and before the held ones went: still behind them.
        XCTAssertTrue(queue.holds("s"))
        let next = queue.drain()
        XCTAssertEqual(next.keys, ["d", "k", "s"])
        XCTAssertNil(next.start)
        XCTAssertTrue(queue.isIdle)
        XCTAssertFalse(queue.holds("x"))
    }

    func testTheSwitchKeyPressedAgainHasItsTurnBetweenTheLetters() {
        var queue = QuickInputSwitch<String>()
        XCTAssertEqual(queue.press(), 1)
        _ = queue.holds("a")
        XCTAssertNil(queue.press(), "one switch at a time")
        _ = queue.holds("b")
        queue.settled(1)
        let first = queue.drain()
        XCTAssertEqual(first.keys, ["a"])
        XCTAssertEqual(first.start, 2)
        XCTAssertEqual(queue.drain().keys, [], "b is for the second source")
        XCTAssertFalse(queue.settled(1), "late news of the first switch")
        XCTAssertTrue(queue.settled(2))
        XCTAssertEqual(queue.drain().keys, ["b"])
        XCTAssertTrue(queue.isIdle)
    }

    func testAPressAfterTheChangeButBeforeTheLettersWentIsNotLost() {
        var queue = QuickInputSwitch<String>()
        _ = queue.press()
        _ = queue.holds("a")
        queue.settled(1)
        XCTAssertNil(queue.press())
        let next = queue.drain()
        XCTAssertEqual(next.keys, ["a"])
        XCTAssertEqual(next.start, 2)
    }

    func testGivingUpLosesNoLetter() {
        var queue = QuickInputSwitch<String>()
        _ = queue.press()
        _ = queue.holds("a")
        _ = queue.press()
        _ = queue.holds("b")
        XCTAssertEqual(queue.giveUp(), ["a", "b"])
        XCTAssertTrue(queue.isIdle)
    }

    // MARK: What a press means

    func testPresses() {
        XCTAssertEqual(QuickInputSwitchPolicy.press(isRepeat: false, capsLockIsOn: false), .switchSource)
        XCTAssertEqual(QuickInputSwitchPolicy.press(isRepeat: true, capsLockIsOn: false), .nothing)
        XCTAssertEqual(QuickInputSwitchPolicy.press(isRepeat: false, capsLockIsOn: true), .capsLockOff)
    }

    func testTheOtherSource() {
        let sources = ["ABC", "Korean", "Japanese"]
        XCTAssertEqual(QuickInputSwitchPolicy.other(than: "Korean", last: "ABC", in: sources), "ABC")
        XCTAssertEqual(QuickInputSwitchPolicy.other(than: "Korean", last: "Korean", in: sources), "Japanese")
        XCTAssertEqual(QuickInputSwitchPolicy.other(than: "Japanese", last: "Gone", in: sources), "ABC")
        XCTAssertNil(QuickInputSwitchPolicy.other(than: "ABC", last: nil, in: ["ABC"]))
    }

    func testTrouble() {
        func trouble(_ sources: Int = 2, hyper: UInt32? = nil, trusted: Bool = true) -> QuickInputSwitchPolicy.Trouble? {
            QuickInputSwitchPolicy.trouble(sources: sources, source: 0x39, hyperSource: hyper, trusted: trusted)
        }
        XCTAssertNil(trouble())
        XCTAssertNil(trouble(hyper: 0xE6))
        XCTAssertEqual(trouble(1, trusted: false), .oneSource)
        XCTAssertEqual(trouble(hyper: 0x39), .hyperKey)
        XCTAssertEqual(trouble(trusted: false), .accessibility)
    }

    // MARK: The mapping

    func testTheKeyGoesToTheTapUnlessItIsTheHyperKey() {
        let caps: UInt32 = 0x39, escape = KeyRemap(from: 0x39, to: 0x29)
        XCTAssertEqual(HIDKeyMapping.desired(remaps: [escape], hyperSource: nil, inputSwitch: caps), [HIDKeyMapping.pair(caps, 0x6E)])
        XCTAssertEqual(HIDKeyMapping.desired(remaps: [], hyperSource: caps, inputSwitch: caps), [HIDKeyMapping.pair(caps, HIDKeyMapping.f18)])
        XCTAssertEqual(HIDKeyMapping.desired(remaps: [escape], hyperSource: nil), [HIDKeyMapping.pair(caps, 0x29)])
        XCTAssertEqual(Int(QuickInputSwitchPolicy.keyCode), kVK_F19)
    }

    func testTheGuardGivesTheKeysBackWhenAOMIsGoneAndOnlyThen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The script itself, with a pipe that ends as it does when AOM dies.
        func run(_ words: String, _ name: String) throws -> Bool {
            let file = folder.appendingPathComponent(name).path
            let result = AOMProcessRunner.run("/bin/sh", ["-c", KeyMappingGuard.script, "guard", "/usr/bin/touch", file], timeout: 10,
                                              input: Data(words.utf8))
            XCTAssertTrue(result.succeeded, result.stderrText)
            return FileManager.default.fileExists(atPath: file)
        }
        XCTAssertTrue(try run("", "gone"))
        XCTAssertFalse(try run("done\n", "quit"))
    }

    // MARK: The tap

    private final class Desk {
        var started: [Int] = [], caps: [Bool] = [], sent: [(code: Int64, down: Bool)] = [], barriers = 0
        var timers: [(TimeInterval, () -> Void)] = []
        var place = QuickInputSwitchTap.Place(pid: 1)
        lazy var tap: QuickInputSwitchTap = {
            let tap = QuickInputSwitchTap(holds: true, start: { [unowned self] in started.append($0) },
                                          capsLock: { [unowned self] in caps.append($0) })
            tap.later = { [unowned self] in timers.append(($0, $1)) }
            tap.place = { [unowned self] in place }
            tap.sendBarrier = { [unowned self] in barriers += 1 }
            tap.send = { [unowned self] event, _ in sent.append((event.getIntegerValueField(.keyboardEventKeycode), event.type == .keyDown)) }
            return tap
        }()

        /// True when the key went on at once.
        @discardableResult
        func key(_ code: Int, down: Bool = true, tag: Int64 = 0, flags: CGEventFlags = [], isRepeat: Bool = false) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
            return tap.receive(down ? .keyDown : .keyUp, event, nil) != nil
        }
        func barrier() { key(Int(QuickInputSwitchTap.barrierKey), down: false, tag: SyntheticInput.selfTag) }
        func fire(_ delay: TimeInterval) {
            let due = timers.filter { $0.0 == delay }
            timers.removeAll { $0.0 == delay }
            due.forEach { $0.1() }
        }
    }

    func testLettersWaitInTheTapAndFollowTheBarrier() {
        let desk = Desk()
        XCTAssertTrue(desk.key(kVK_ANSI_A), "a key without a switch passes")
        XCTAssertFalse(desk.key(kVK_F19))
        XCTAssertEqual(desk.started, [1])
        XCTAssertFalse(desk.key(kVK_ANSI_D))
        XCTAssertFalse(desk.key(kVK_F19, down: false))
        XCTAssertFalse(desk.key(kVK_ANSI_D, down: false))
        XCTAssertTrue(desk.key(kVK_Space, tag: SyntheticInput.selfTag, flags: .maskControl), "AOM's own shortcut must get through")
        desk.tap.settle(1)
        XCTAssertEqual(desk.barriers, 1)
        XCTAssertTrue(desk.sent.isEmpty)
        desk.barrier()
        XCTAssertEqual(desk.sent.map(\.code), [Int64(kVK_ANSI_D), Int64(kVK_ANSI_D)])
        XCTAssertEqual(desk.sent.map(\.down), [true, false])
        XCTAssertTrue(desk.key(kVK_ANSI_K))
    }

    func testASwitchThatNeverComesEndsTheWait() {
        let desk = Desk()
        desk.key(kVK_F19)
        desk.key(kVK_ANSI_D)
        desk.fire(QuickInputSwitchPolicy.patience)
        XCTAssertEqual(desk.barriers, 1)
        // A password field took the keyboard: no barrier comes back.
        desk.fire(0.05)
        XCTAssertEqual(desk.sent.map(\.code), [Int64(kVK_ANSI_D)])
        XCTAssertTrue(desk.key(kVK_ANSI_K))
        // Without a letter there is nothing to send.
        desk.key(kVK_F19)
        desk.tap.settle(2)
        XCTAssertEqual(desk.barriers, 1)
        XCTAssertTrue(desk.key(kVK_ANSI_K))
    }

    /// 9.6.2: what was typed for one app doesn't land in another, or in a password field.
    func testLettersThatWaitedDontFollowToAnotherPlace() {
        for now in [QuickInputSwitchTap.Place(pid: 2), .init(pid: 1, isSecure: true), .init(pid: 1, isLocked: true)] {
            let desk = Desk()
            desk.key(kVK_Shift)
            desk.key(kVK_F19)
            desk.key(kVK_ANSI_D)
            desk.key(kVK_ANSI_D, down: false)
            desk.key(kVK_ANSI_A, down: false)
            desk.place = now
            desk.fire(QuickInputSwitchPolicy.patience)
            desk.fire(0.05)
            XCTAssertEqual(desk.sent.map(\.code), [Int64(kVK_ANSI_A)], "a key that was down before comes up")
            XCTAssertTrue(desk.key(kVK_ANSI_K))
        }
    }

    func testBarrierDoesNotSendOldLettersOrStartAnotherSwitchInANewPlace() {
        for now in [QuickInputSwitchTap.Place(pid: 2), .init(pid: 1, isSecure: true), .init(pid: 1, isLocked: true)] {
            let desk = Desk()
            XCTAssertTrue(desk.key(kVK_ANSI_A))
            desk.key(kVK_F19)
            desk.key(kVK_ANSI_D)
            desk.key(kVK_ANSI_D, down: false)
            desk.key(kVK_ANSI_A, isRepeat: true)
            desk.key(kVK_ANSI_A, down: false)
            desk.key(kVK_F19, down: false)
            desk.key(kVK_F19)
            desk.key(kVK_ANSI_K)
            desk.tap.settle(1)
            desk.place = now
            desk.barrier()
            XCTAssertEqual(desk.sent.map(\.code), [Int64(kVK_ANSI_A)])
            XCTAssertEqual(desk.started, [1])
            XCTAssertTrue(desk.key(kVK_ANSI_S))
        }
    }

    func testNewAppsFirstLetterDoesNotWaitBehindOldAppsSwitch() {
        let desk = Desk()
        desk.key(kVK_F19)
        desk.key(kVK_ANSI_D)
        desk.place = .init(pid: 2)
        XCTAssertTrue(desk.key(kVK_ANSI_K))
        desk.tap.settle(1)
        desk.barrier()
        XCTAssertTrue(desk.sent.isEmpty)
    }

    func testHoldingTurnsCapitalsOnAndTheNextPressTurnsThemOff() {
        let desk = Desk()
        desk.key(kVK_F19)
        desk.key(kVK_F19, isRepeat: true)
        XCTAssertEqual(desk.started, [1])
        desk.tap.settle(1)
        desk.fire(QuickInputSwitchPolicy.holdForCapsLock)
        XCTAssertEqual(desk.caps, [true])
        desk.key(kVK_F19, down: false)
        desk.key(kVK_F19, flags: .maskAlphaShift)
        XCTAssertEqual(desk.caps, [true, false])
        XCTAssertEqual(desk.started, [1], "capitals off, and the source stays")
    }

    func testTypingWithTheKeyStillDownIsNoHold() {
        let desk = Desk()
        desk.key(kVK_F19)
        desk.key(kVK_ANSI_D)
        desk.fire(QuickInputSwitchPolicy.holdForCapsLock)
        XCTAssertEqual(desk.caps, [])
        let short = Desk()
        short.key(kVK_F19)
        short.key(kVK_F19, down: false)
        short.fire(QuickInputSwitchPolicy.holdForCapsLock)
        XCTAssertEqual(short.caps, [])
    }
}
