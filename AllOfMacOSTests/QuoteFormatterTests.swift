import XCTest
@testable import AOMCore

final class QuoteFormatterTests: XCTestCase {
    func testRemovedPartsAreOnlyInWhole() {
        let base = "HTTPS://example.org/a%23b"
        for tail in ["?a=1#b", "#only", "?", "#"] {
            let source = QuoteFormatter.source(title: "A\nB", url: base + tail)
            XCTAssertEqual(source, QuoteSource(title: "A B", address: base, whole: base + tail))
        }
        XCTAssertNil(QuoteFormatter.source(title: "Page", url: base)?.whole)
        XCTAssertEqual(QuoteFormatter.source(title: base + "?x", url: base + "?x")?.title, "")
    }

    func testUnsupportedSources() {
        for address in ["", "file:///tmp/test", "ftp://example.org", "http:///a", "https://@example.org",
                        "https://user@example.org", "https://example.org\nx", "https://example.org:90000"] {
            XCTAssertFalse(QuoteFormatter.isAddress(address))
            XCTAssertNil(QuoteFormatter.source(title: "No", url: address))
        }
    }

    func testMarkdownAndDocument() {
        let body = "한글 👩‍💻\r\n\r\n![x](a) <b>"
        XCTAssertEqual(QuoteFormatter.text(body, title: "", address: "", as: .markdown), body)
        XCTAssertEqual(QuoteFormatter.text(body, title: "Guide.pdf", address: "", as: .plain), body + "\n\nGuide.pdf")
        XCTAssertEqual(QuoteFormatter.text(body, title: "[Guide]", address: "https://example.org/(a)", as: .markdown),
                       "> 한글 👩‍💻\n>\n> \\!\\[x\\]\\(a\\) \\<b\\>\n\n— [\\[Guide\\]](https://example.org/%28a%29)")
    }
}
