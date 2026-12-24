import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.4: ⌘V in the Finder with a picture.
final class FinderPicturesTests: XCTestCase {
    private func choice(_ types: String...) -> String? { PastedPicture.choice(of: types).map { "\($0.type) .\($0.fileExtension)" } }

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

    /// The first tool that wants the key gets it; without one it is the Finder's.
    @MainActor func testKeysInTheFinder() throws {
        let keys = FinderKeys()
        defer { keys.release("a"); keys.release("b") }
        var wanted = true, ran: [String] = []
        let done = expectation(description: "both ran")
        done.expectedFulfillmentCount = 2
        keys.claim(.init(id: "b", key: .paste, wants: { true }, run: { ran.append("b"); done.fulfill() }), rank: 10)
        keys.claim(.init(id: "a", key: .paste, wants: { wanted }, run: { ran.append("a"); done.fulfill() }))
        func press(_ code: CGKeyCode, _ flags: CGEventFlags, tag: Int64 = 0) throws -> Bool {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            return keys.receive(.keyDown, event) != nil
        }
        XCTAssertFalse(try press(9, .maskCommand))
        wanted = false
        XCTAssertFalse(try press(9, .maskCommand))
        XCTAssertTrue(try press(9, [.maskCommand, .maskAlternate]), "⌥⌘V is the Finder's")
        XCTAssertTrue(try press(7, .maskCommand))
        XCTAssertTrue(try press(9, .maskCommand, tag: SyntheticInput.selfTag))
        wait(for: [done], timeout: 5)
        XCTAssertEqual(ran, ["a", "b"])
    }
}
