import AppKit
import AOMCore
import Combine
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 08-2, 09-1): what AOM looked at twice a second, all day.
@MainActor
final class AOM92WatchTests: XCTestCase {
    // MARK: Someone at the screen

    func testTheScreenIsInUseUntilTheMacSleepsOrLocks() {
        let workspace = NotificationCenter(), session = NotificationCenter()
        let use = AOMScreenUse(workspace: workspace, session: session)
        XCTAssertTrue(use.isInUse)
        let locked = Notification.Name("com.apple.screenIsLocked"), unlocked = Notification.Name("com.apple.screenIsUnlocked")
        session.post(name: locked, object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertFalse(use.isInUse, "the displays are on, the lock is still there")
        session.post(name: unlocked, object: nil)
        XCTAssertTrue(use.isInUse)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(use.isInUse, "awake with the displays off")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertTrue(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(use.isInUse)
    }

    func testUnlockDoesNotBringBackASwitchedAwaySession() {
        let workspace = NotificationCenter(), session = NotificationCenter()
        let use = AOMScreenUse(workspace: workspace, session: session, locked: true)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(use.isInUse)
    }

    func testAFollowerHearsOfEachChangeOnce() {
        let workspace = NotificationCenter(), use = AOMScreenUse(workspace: workspace, session: NotificationCenter())
        var heard: [Bool] = []
        let follower = use.$isInUse.sink { heard.append($0) }
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(heard, [true, false, true])
        follower.cancel()
    }

    // MARK: Password fields

    func testOnlyAChordAHotKeyCanHoldNeedsTheWatch() {
        func trigger(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Trigger {
            Trigger(name: "key", input: .keyboardShortcut(KeyboardShortcut(keyCode: code, modifiers: modifiers)))
        }
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([]))
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([trigger(122, []), trigger(4, [.function]), trigger(4, [.shift])]))
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([trigger(4, [.command, .function])]), "no hot key has fn")
        XCTAssertTrue(KeyboardMonitor.hasSecureStandIns([trigger(122, []), trigger(4, [.option])]))
    }

    func testANewPageOfBindingsKeepsWhatIsTrueOfThePasswordField() {
        let book = KeyChordBook(now: .init(recordsShortcut: { false }, isOn: { true }, allowsTriggers: { true }, front: { nil }, escapeCloses: { false }))
        let chord = KeyTapChord(KeyboardShortcut(keyCode: 4, modifiers: [.command]))
        var page = KeyChordBook.Page()
        page.builtins = [chord]
        book.write { $0.secureInput = true }
        book.turn(to: page)
        book.write { XCTAssertTrue($0.secureInput); XCTAssertEqual($0.builtins, [chord]) }
    }

    // MARK: Mission Control

    private let thumbnail = MissionControlThumbnail(title: "Notes", identifier: "com.apple.Notes.space.1", frame: .zero)

    private func watch(_ findings: [[MissionControlThumbnail]?], defaults: UserDefaults, done: XCTestExpectation,
                       told: AOMLocked<[Bool]>, queue: DispatchQueue) -> MissionControlWatch {
        let left = AOMLocked(findings)
        return MissionControlWatch(queue: queue, defaults: defaults, mayLook: { true }, look: {
            left.withValue { left in
                guard !left.isEmpty else { return nil }
                let next = left.removeFirst()
                if left.isEmpty { done.fulfill() }
                return next
            }
        }, tell: { run, finding in
            XCTAssertEqual(run, 7)
            told.withValue { $0.append(finding != nil) }
        }, secondsSinceInput: { 0 })
    }

    func testMainHearsOnlyWhenMissionControlOpensShowsAndCloses() {
        let queue = DispatchQueue(label: "AOM92WatchTests"), told = AOMLocked<[Bool]>([]), done = expectation(description: "every look")
        let watch = watch([nil, nil, [thumbnail], [thumbnail], nil, nil], defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "MCA"),
                          done: done, told: told, queue: queue)
        watch.start(run: 7)
        watch.expectOpening()
        wait(for: [done], timeout: 20)
        watch.stop()
        queue.sync {}
        XCTAssertEqual(told.value, [true, true, false])
    }

    func testAnOpeningNobodyAnnouncedIsRemembered() {
        let defaults = TriggerSuppression.defaultsForCurrentProcess(tag: "MCB"), queue = DispatchQueue(label: "AOM92WatchTests")
        for (announced, name) in [(false, "found by the backstop"), (true, "said by the Dock")] {
            let done = expectation(description: name)
            let watch = watch([[thumbnail]], defaults: defaults, done: done, told: AOMLocked([]), queue: queue)
            if announced { queue.suspend() }
            watch.start(run: 7)
            if announced { watch.expectOpening(); queue.resume() }
            wait(for: [done], timeout: 20)
            watch.stop()
            queue.sync {}
            XCTAssertEqual(defaults.object(forKey: MissionControlWatch.announcedKey) as? Bool, announced, name)
        }
    }

    func testAskingWhetherAOMIsPausedWakesNobody() {
        let service = TriggerSuppression(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "MCC"), schedulesExpiry: false)
        service.pause(for: 60)
        let answered = expectation(description: "asked elsewhere")
        DispatchQueue.global().async { XCTAssertTrue(service.isPaused); answered.fulfill() }
        wait(for: [answered], timeout: 5)
        service.resume()
        XCTAssertFalse(service.isPaused)
    }
}
