import AppKit
import XCTest
@testable import AllOfMacOS

/// Exercise the controller's real save path without a panel, calendar, or user defaults.
@MainActor
final class QuickEntryDraftTests: XCTestCase {
    func testPendingWriteFreezesItsDestinationAndNeverErasesTheNextDraft() async throws {
        var writes = 0
        let field = QuickEntryController(destination: .reminder, remember: { _ in }) { text, target in
            writes += 1
            XCTAssertEqual(text, "내일 3시 회의")
            XCTAssertEqual(target, .reminder)
            return .saved("Saved A")
        }
        field.text = "내일 3시 회의"
        let saving = try XCTUnwrap(field.save())
        XCTAssertTrue(field.saving)
        XCTAssertNil(field.save(), "Only one submission at a time")
        field.destination = .note
        field.text = "Second draft"
        await saving.value
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(field.saving)
        XCTAssertEqual(field.text, "Second draft")
        XCTAssertNil(field.outcome)
    }

    func testTypingTheSameTextAgainAndClosingInvalidateOldReceipts() async throws {
        let field = QuickEntryController(destination: .note, remember: { _ in }) { _, _ in .saved("Old") }
        field.text = "A"
        let first = try XCTUnwrap(field.save())
        field.text = "B"
        field.text = "A"
        await first.value
        XCTAssertEqual(field.text, "A")
        XCTAssertNil(field.outcome)
        let second = try XCTUnwrap(field.save())
        field.close()
        await second.value
        XCTAssertEqual(field.text, "", "9.3.1: what was saved is not there to be saved again")
        XCTAssertNil(field.outcome, "A closed session must not post a success to a later one")
        field.text = "A"
        let third = try XCTUnwrap(field.save())
        await third.value
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.outcome, .saved("Old"))
        field.text = "New"
        XCTAssertNil(field.outcome)
    }

    func testLateFailureDoesNotAttachInstructionsToAnotherDestination() async throws {
        let failure = QuickEntryStore.Outcome.failed(title: "Failed", why: "No list", fix: "Open Reminders")
        let field = QuickEntryController(destination: .reminder, remember: { _ in }) { _, _ in failure }
        field.text = "Draft"
        let first = try XCTUnwrap(field.save())
        field.destination = .event
        field.destination = .reminder
        await first.value
        XCTAssertNil(field.outcome)
        let second = try XCTUnwrap(field.save())
        await second.value
        XCTAssertEqual(field.outcome, failure)
        XCTAssertEqual(field.text, "Draft")
        field.destination = .event
        XCTAssertNil(field.outcome)
    }

    func testMarkedTextKeepsEscapeAndCommandReturnAndOnlyPrivacyIsALink() {
        for code: UInt16 in [36, 76, 53] {
            let flags: NSEvent.ModifierFlags = code == 53 ? [] : .command
            XCTAssertNil(QuickEntryController.action(keyCode: code, modifiers: flags, composing: true))
            XCTAssertEqual(QuickEntryController.action(keyCode: code, modifiers: flags, composing: false),
                           code == 53 ? .close : .save)
        }
        XCTAssertNil(QuickEntryController.action(keyCode: 36, modifiers: [], composing: false))
        XCTAssertNil(QuickEntryController.action(keyCode: 36, modifiers: [.command, .shift], composing: false))
        XCTAssertNil(QuickEntryController.action(keyCode: 76, modifiers: [.command, .option], composing: false))
        XCTAssertNil(QuickEntryController.action(keyCode: 53, modifiers: .control, composing: false))
        XCTAssertEqual(QuickEntryController.action(keyCode: 76, modifiers: [.command, .numericPad], composing: false), .save)
        let permission = "Allow it in System Settings › Privacy & Security › Reminders"
        XCTAssertTrue(QuickEntryController.opensPrivacy(permission, destination: .reminder))
        XCTAssertFalse(QuickEntryController.opensPrivacy(permission, destination: .note))
        XCTAssertFalse(QuickEntryController.opensPrivacy("Open Reminders and make a list", destination: .reminder))
        XCTAssertFalse(QuickEntryController.opensPrivacy("Add a day or time, or save it as a note", destination: .event))
    }
}
