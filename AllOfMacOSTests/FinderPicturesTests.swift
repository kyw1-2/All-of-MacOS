import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.4: ⌘V in the Finder with a picture.
final class FinderPicturesTests: XCTestCase {
    private func choice(_ types: String...) -> String? { PastedPicture.choice(of: types).map { "\($0.type) .\($0.fileExtension)" } }

    @MainActor
    func testPasteCannotSaveAPictureCopiedAfterTheKeyPress() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setData(Data([1]), forType: .png))
        let pressed = board.changeCount
        XCTAssertEqual(FinderPictures.picture(on: board, at: pressed)?.data, Data([1]))
        board.clearContents()
        XCTAssertTrue(board.setData(Data([2]), forType: .png))
        XCTAssertNil(FinderPictures.picture(on: board, at: pressed))
        XCTAssertEqual(FinderPictures.picture(on: board, at: board.changeCount)?.data, Data([2]))
    }

    func testWhichOfTheClipboardIsWritten() {
        XCTAssertEqual(choice("public.tiff", "public.png"), "public.png .png")
        XCTAssertEqual(choice("public.html", "public.jpeg", "public.tiff"), "public.jpeg .jpg")
        XCTAssertEqual(choice("public.tiff"), "public.tiff .png")
        XCTAssertEqual(choice("com.adobe.pdf", "public.tiff"), "public.tiff .png")
        XCTAssertEqual(choice("com.adobe.pdf"), "com.adobe.pdf .pdf")
        XCTAssertNil(choice("public.utf8-plain-text"))
        XCTAssertNil(choice("public.file-url", "public.png"), "the Finder pastes files itself")
        XCTAssertTrue(PastedPicture.hasWords(["public.png", "public.utf8-plain-text"]))
        XCTAssertFalse(PastedPicture.hasWords(["public.png", "public.html"]))
    }

    func testTheNameAndTheBytes() throws {
        let time = Date(timeIntervalSince1970: 1_798_111_865)
        XCTAssertEqual(PastedPicture.name(at: time, fileExtension: "png", timeZone: TimeZone(secondsFromGMT: 9 * 3600)!), "Pasted Image 2026-12-24 at 20.31.05.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let tiff = try XCTUnwrap(bitmap.tiffRepresentation)
        let png = try XCTUnwrap(PastedPicture.bytes(tiff, type: "public.tiff"))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(NSBitmapImageRep(data: png)?.pixelsWide, 4)
        XCTAssertEqual(PastedPicture.bytes(Data([1, 2]), type: "public.jpeg"), Data([1, 2]))
        XCTAssertNil(PastedPicture.bytes(Data([1, 2]), type: "public.tiff"))
    }

    /// The first helper that wants a key speaks for it; without one it is the Finder's.
    func testKeysInTheFinder() {
        let paste = KeyTapChord(keyCode: 9, modifiers: CGEventFlags.maskCommand.rawValue)
        let hasCut = AOMLocked(true), hasPicture = AOMLocked(true)
        let judges: [(chords: Set<KeyTapChord>, judge: @Sendable (KeyTapKey) -> KeyTapVerdict)] = [
            ([paste], { _ in hasCut.value ? .mine(app: "cut") : .theirs }), ([paste], { _ in hasPicture.value ? .mine(app: "picture") : .theirs })]
        func press(_ code: UInt16, _ flags: CGEventFlags) -> KeyTapVerdict { AOMFrontAppKeys.verdict(KeyTapKey(kind: .down, keyCode: code, flags: flags), judges) }
        XCTAssertEqual(press(9, .maskCommand), .mine(app: "cut"))
        hasCut.value = false
        XCTAssertEqual(press(9, .maskCommand), .mine(app: "picture"))
        XCTAssertEqual(press(9, [.maskCommand, .maskAlternate]), .theirs, "⌥⌘V is the Finder's")
        XCTAssertEqual(press(7, .maskCommand), .theirs)
        hasPicture.value = false
        XCTAssertEqual(press(9, .maskCommand), .theirs)
    }
}
