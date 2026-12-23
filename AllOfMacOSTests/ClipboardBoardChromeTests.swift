import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ClipboardBoardChromeTests: XCTestCase {
    func testCardCountsSmallGraphemesImmediatelyAndDefersLargeClips() {
        XCTAssertNil(ClipboardCardSnippet.immediateCount(nil))
        XCTAssertEqual(ClipboardCardSnippet.immediateCount(""), 0)
        XCTAssertEqual(ClipboardCardSnippet.immediateCount("한e\u{301}\r\n"), 3)
        XCTAssertEqual(ClipboardCardSnippet.immediateCount(String(repeating: "a", count: 512)), 512)
        XCTAssertNil(ClipboardCardSnippet.immediateCount(String(repeating: "a", count: 513)))
        XCTAssertNil(ClipboardCardSnippet.immediateCount(String(repeating: "한", count: 171)))
    }

    func testCardPromotesOnlyShortSingleLineSnippets() {
        XCTAssertFalse(ClipboardCardSnippet.isShort(""))
        XCTAssertFalse(ClipboardCardSnippet.isShort("a\r\nb"))
        XCTAssertTrue(ClipboardCardSnippet.isShort(String(repeating: "한", count: 36)))
        XCTAssertFalse(ClipboardCardSnippet.isShort(String(repeating: "한", count: 37)))
    }

    func testConcealedCardHasNoDerivedTitleOrDragRepresentations() {
        let preferences = ClipboardPreferences.shared
        let previous = preferences.concealSecrets
        preferences.concealSecrets = true
        defer { preferences.concealSecrets = previous }

        let sample = "deploy token ghp_" + String(repeating: "a1", count: 12)
        let entry = ClipboardEntry(title: sample, text: sample, items: [])
        XCTAssertTrue(ClipboardSecretDisplay.conceals(entry))
        XCTAssertEqual(ClipboardCardTitle.header(entry, concealed: true), ClipboardSecretDisplay.rowLabel)
        XCTAssertTrue(ClipboardStudioDrag.provider(for: entry).registeredTypeIdentifiers.isEmpty)
        XCTAssertFalse(ClipboardStudioDrag.canPin(entry, to: UUID()))
    }

    func testOrdinaryCardKeepsContentAndPinIdentityButAnExpiredCardOffersNeither() {
        let board = UUID()
        var entry = ClipboardEntry(title: "Hello", text: "Hello\nworld", items: [])
        let provider = ClipboardStudioDrag.provider(for: entry)
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(PasteClipboardDrag.entryType))
        XCTAssertTrue(provider.canLoadObject(ofClass: NSString.self))
        XCTAssertTrue(ClipboardStudioDrag.canPin(entry, to: board))
        entry.pinboardIDs.insert(board)
        XCTAssertFalse(ClipboardStudioDrag.canPin(entry, to: board))
        XCTAssertTrue(ClipboardStudioDrag.canPin(entry, to: UUID()))
        entry.expiresAt = .distantPast
        XCTAssertFalse(ClipboardStudioDrag.canPin(entry, to: UUID()))
        XCTAssertTrue(ClipboardStudioDrag.provider(for: entry).registeredTypeIdentifiers.isEmpty)
    }

    /// Re-review 04-15: a clip's preview is cut and told from code once.
    func testASnippetIsMadeOncePerContent() {
        var entry = ClipboardEntry(title: "Code", text: "let a = 1\nreturn a", items: [])
        let first = ClipboardSnippet.of(entry, limit: 280)
        XCTAssertTrue(first.isCode)
        XCTAssertFalse(first.isCut)
        XCTAssertTrue(ClipboardSnippet.of(entry, limit: 280) === first)
        XCTAssertFalse(ClipboardSnippet.of(entry, limit: 9) === first)
        XCTAssertTrue(ClipboardSnippet.of(entry, limit: 9).isCut)
        entry.text = "Hello"
        entry.contentRevision = UUID()
        XCTAssertEqual(ClipboardSnippet.of(entry, limit: 280).text, "Hello")
        XCTAssertTrue(ClipboardSnippet.of(entry, limit: 280).isShort)
        XCTAssertFalse(ClipboardSnippet("한글과 글", limit: 5).isCut, "exactly as long")
    }

    /// Re-review 04-17: a dragged picture is read when an app asks for it.
    func testADraggedPictureIsHandedOverAsItWasCopied() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let entry = ClipboardEntry(title: "Image", kind: .image, items: [[NSPasteboard.PasteboardType.png.rawValue: png]])
        let provider = ClipboardStudioDrag.provider(for: entry)
        XCTAssertEqual(Array(provider.registeredTypeIdentifiers.prefix(2)), ["public.png", "public.tiff"])
        let handed = expectation(description: "both kinds")
        handed.expectedFulfillmentCount = 2
        provider.loadDataRepresentation(forTypeIdentifier: "public.png") { data, _ in
            XCTAssertEqual(data, png)
            handed.fulfill()
        }
        provider.loadDataRepresentation(forTypeIdentifier: "public.tiff") { data, _ in
            XCTAssertEqual(data.flatMap { NSBitmapImageRep(data: $0) }?.pixelsWide, 4)
            handed.fulfill()
        }
        wait(for: [handed], timeout: 10)
    }

    /// Re-review 04-16: the editor counts once the typing rests, not at every letter.
    func testTheClipEditorsCount() {
        XCTAssertEqual(ClipboardPreviewCache.summary(of: "one two\r\nthree").line, "13 characters · 3 words · 2 lines")
        XCTAssertEqual(ClipboardPreviewCache.summary(of: "").line, "0 characters · 0 words · 0 lines")
        XCTAssertTrue(ClipboardRichTextModel.isSavable("한"))
        XCTAssertFalse(ClipboardRichTextModel.isSavable(" \n\t"))
    }

    func testDefaultTitlesDescribeTheKindWithoutOverwritingUserLabels() {
        var entry = ClipboardEntry(title: "Hello", text: "Hello\nworld", items: [])
        XCTAssertEqual(ClipboardCardTitle.header(entry, concealed: false), "Text")
        entry.title = "Greeting"
        XCTAssertEqual(ClipboardCardTitle.header(entry, concealed: false), "Greeting")
        let files = ["first.txt", "second.txt"].map {
            [NSPasteboard.PasteboardType.fileURL.rawValue: Data("file:///tmp/\($0)".utf8)]
        }
        let pair = ClipboardEntry(title: "first.txt, second.txt", kind: .file, items: files)
        XCTAssertEqual(ClipboardCardTitle.header(pair, concealed: false), "2 Files")
        XCTAssertEqual(ClipboardCardTitle.header(pair, concealed: true), ClipboardSecretDisplay.rowLabel)
    }

    func testBothCardSurfacesUseOpaqueReadableColors() {
        let palette: [NSColor] = [
            .white, .black, .init(srgbRed: 0.97, green: 0.81, blue: 0.02, alpha: 1),
            .init(srgbRed: 0.25, green: 0.52, blue: 0.96, alpha: 1),
            .init(srgbRed: 0.50, green: 0.50, blue: 0.50, alpha: 0.6)
        ]
        for dark in [false, true] {
            for increased in [false, true] {
                for color in palette {
                    let style = ClipboardBannerStyle.resolve(color, dark: dark, increasedContrast: increased)
                    let ink = NSColor(style.ink)
                    let fill = NSColor(style.fill)
                    let fg = ClipboardBannerStyle.luminance(ink)
                    let bg = ClipboardBannerStyle.luminance(fill)
                    XCTAssertEqual(ink.alphaComponent, 1, accuracy: 0.001)
                    XCTAssertEqual(fill.alphaComponent, 1, accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual((max(bg, fg) + 0.05) / (min(bg, fg) + 0.05),
                                                increased ? 6.999 : 4.999)
                }
            }
        }
    }
}
