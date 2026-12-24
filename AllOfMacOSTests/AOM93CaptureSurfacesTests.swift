import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U2): the Quick Access card, the large preview and a pin on the screen
/// have the gallery's words, order and keys.
@MainActor
final class AOM93CaptureSurfacesTests: XCTestCase {
    private func capture(_ kind: CaptureKind = .area, file: URL? = nil) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: kind, capturedAt: Date(), windowTitle: nil, fileURL: file)
    }

    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: url)
        return url
    }

    /// A key as macOS sends it. `typed`: what the input source makes of it.
    private func press(_ code: UInt16, _ letter: String, _ modifiers: NSEvent.ModifierFlags = [], typed: String? = nil) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                       characters: letter, charactersIgnoringModifiers: typed ?? letter, isARepeat: false, keyCode: code))
    }

    // MARK: Quick Access

    func testTheCardOfAPictureHasOneListForItsMenuKeysAndButtons() throws {
        let card = QuickAccessOverlayController(entry: try capture())
        XCTAssertEqual(card.actions.compactMap(\.verb), [.copy, .annotate, .save, .saveAs, .pinToScreen, .share, .quickLook, .openWith, .showInFinder,
                                                         .extractText, .copyTable, .copyCode, .changeImage, .copyFile, .print, .info, .allOpen, .close, .moveToTrash])
        AOMActionChecks.follow(card.actions)
        let change = try XCTUnwrap(card.actions.first { $0.verb == .changeImage })
        XCTAssertEqual(change.choices.first?.title, "Rotate Left")
        XCTAssertEqual(change.choices.last?.title, "Remove Background")
        XCTAssertNotNil(card.actions.first { $0.verb == .openWith }?.fill, "the apps are looked for when the list opens")
        // The ones the card's own buttons ask for.
        for verb in [AOMVerb.close, .pinToScreen, .annotate, .moveToTrash, .copy, .save, .quickLook] {
            XCTAssertTrue(card.actions.contains { $0.verb == verb }, "\(verb)")
        }
    }

    func testTheCardOfARecordingLeavesOutWhatIsForPictures() throws {
        let card = QuickAccessOverlayController(entry: try capture(.videoRecording, file: try file("Clip.mp4")))
        XCTAssertEqual(card.actions.compactMap(\.verb), [.copy, .editRecording, .save, .saveAs, .share, .quickLook, .openWith, .showInFinder,
                                                         .info, .allOpen, .close, .moveToTrash])
        AOMActionChecks.follow(card.actions)
    }

    func testKeysOnTheCard() throws {
        let card = QuickAccessOverlayController(entry: try capture())
        func verb(_ code: UInt16, _ letter: String, _ modifiers: NSEvent.ModifierFlags = [], typed: String? = nil) throws -> AOMVerb? {
            card.meant(by: try press(code, letter, modifiers, typed: typed))?.verb
        }
        // Alone.
        XCTAssertEqual(try verb(36, "\r"), .save)
        XCTAssertEqual(try verb(76, "\u{3}"), .save)
        XCTAssertEqual(try verb(53, "\u{1B}"), .close)
        XCTAssertEqual(try verb(49, " "), .quickLook)
        XCTAssertNil(try verb(51, "\u{7F}"), "it may be meant for the app at work")
        XCTAssertNil(try verb(8, "c"))
        // With ⌘.
        XCTAssertNil(try verb(76, "\u{3}", .command))
        XCTAssertEqual(try verb(8, "c", .command), .copy)
        XCTAssertEqual(try verb(14, "e", .command), .annotate)
        XCTAssertEqual(try verb(1, "s", .command), .save)
        XCTAssertEqual(try verb(1, "S", [.command, .shift]), .saveAs)
        XCTAssertEqual(try verb(35, "p", .command), .pinToScreen)
        XCTAssertEqual(try verb(16, "y", .command), .quickLook)
        XCTAssertEqual(try verb(13, "w", .command), .close)
        XCTAssertEqual(try verb(51, "\u{7F}", .command), .moveToTrash)
        XCTAssertNil(try verb(51, "\u{7F}", [.command, .shift]))
        // ⌥ keeps the card after Copy and turns the question of Save round.
        XCTAssertEqual(try verb(8, "c", [.command, .option]), .copy)
        XCTAssertEqual(try verb(1, "s", [.command, .option]), .save)
        XCTAssertNil(try verb(13, "w", [.command, .option]))
        // With the Korean input source on.
        XCTAssertEqual(try verb(8, "c", .command, typed: "ㅊ"), .copy)
        XCTAssertEqual(try verb(35, "p", .command, typed: "ㅔ"), .pinToScreen)
    }

    // MARK: The large preview

    func testTheLargePreviewHasTheGallerysActionsWithoutThoseOfThePage() throws {
        let entry = try capture()
        var ended: [Bool] = []
        let list = CaptureActionList(captures: try XCTUnwrap(CaptureSelectionSnapshot([entry])),
                                     page: CaptureActionList.Page(copy: { _ in }, save: { _ in }, say: { _, _ in }, ending: { { ended.append($0) } }),
                                     live: { [entry] })
        XCTAssertEqual(list.actions.compactMap(\.verb), [.copy, .annotate, .save, .saveAs, .pinToScreen, .share, .keep, .reopen, .copyTable])
        XCTAssertEqual(ended, [], "nothing has begun")
        AOMActionChecks.follow(list.actions)
        XCTAssertEqual(list.actions.meant(by: try press(1, "s", .command))?.verb, .save)
        XCTAssertEqual(list.actions.meant(by: try press(1, "S", [.command, .shift]))?.verb, .saveAs)
        XCTAssertNil(list.actions.meant(by: try press(16, "y", .command)), "⌘Y closes the window, as it opened it")
    }

    // MARK: Pins

    func testAPinHasOneListForItsMenuKeysAndButtons() throws {
        let pin = PinnedWindow(entry: try capture(), url: nil)
        XCTAssertEqual(pin.actions.compactMap(\.verb), [.copy, .annotate, .save, .saveAs, .share, .extractText, .pinTextAsCard,
                                                        .opacity, .zoom, .frame, .lock, .lockPosition, .close, .closeAll])
        AOMActionChecks.follow(pin.actions)
        let saved = PinnedWindow(entry: try capture(), url: try file("Notes.png"))
        XCTAssertEqual(saved.actions.compactMap(\.verb), [.copy, .annotate, .saveAs, .share, .showInFinder, .extractText, .pinTextAsCard,
                                                          .opacity, .zoom, .frame, .lock, .lockPosition, .close, .closeAll], "it has its file")
        AOMActionChecks.follow(saved.actions)
        XCTAssertEqual(AOMActionBarModel.direct(pin.actions, limit: 3).map(\.verb), [.copy, .annotate, .save])
    }

    func testAPinsMenuMarksWhatIsOn() throws {
        let pin = PinnedWindow(entry: try capture(), url: nil)
        func action(_ verb: AOMVerb) throws -> AOMBarAction { try XCTUnwrap(pin.actions.first { $0.verb == verb }) }
        func marked(_ verb: AOMVerb) throws -> [String] { try action(verb).choices.filter { $0.isOn == true }.map(\.title) }
        XCTAssertEqual(try marked(.opacity), ["100%"])
        try XCTUnwrap(try action(.opacity).choices.first { $0.title == "50%" }).run()
        XCTAssertEqual(try marked(.opacity), ["50%"])
        XCTAssertEqual(pin.alphaValue, 0.5, accuracy: 0.01)

        let shadow = try XCTUnwrap(try action(.frame).choices.first { $0.title == "Shadow" })
        shadow.run()
        XCTAssertEqual(try XCTUnwrap(try action(.frame).choices.first { $0.title == "Shadow" }).isOn, shadow.isOn == false)

        XCTAssertEqual(try action(.lockPosition).isOn, false)
        XCTAssertTrue(pin.isMovableByWindowBackground)
        try action(.lockPosition).run()
        XCTAssertEqual(try action(.lockPosition).isOn, true)
        XCTAssertFalse(pin.isMovableByWindowBackground)
    }

    func testKeysOfAPin() throws {
        let pin = PinnedWindow(entry: try capture(), url: nil)
        func verb(_ code: UInt16, _ letter: String, _ modifiers: NSEvent.ModifierFlags, typed: String? = nil) throws -> AOMVerb? {
            pin.actions.meant(by: try press(code, letter, modifiers, typed: typed))?.verb
        }
        XCTAssertEqual(try verb(17, "t", .command), .lock)
        XCTAssertEqual(try verb(17, "t", .command, typed: "ㅅ"), .lock)
        XCTAssertEqual(try verb(13, "w", .command, typed: "ㅈ"), .close)
        XCTAssertEqual(try verb(1, "s", .command), .save)
        XCTAssertEqual(try verb(1, "S", [.command, .shift]), .saveAs)
        XCTAssertNil(try verb(29, "0", .command), "the size has keys of its own")
        XCTAssertNil(try verb(8, "c", []))
    }
}
