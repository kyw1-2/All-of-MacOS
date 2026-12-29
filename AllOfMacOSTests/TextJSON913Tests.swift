import XCTest
@testable import AllOfMacOS

final class TextJSON913Tests: XCTestCase {
    func testFormattingCannotReinterpretPunctuationAfterACombiningMark() throws {
        for mark in ["\u{301}", "\u{FE0F}", "\u{200D}"] {
            let raw = "{\"item\":\"" + mark + "a b,c: [한글]📎\",\"keep\":42}"
            let formatted = try XCTUnwrap(TextActionTransforms.prettyJSON(raw))
            let decoded = try JSONSerialization.jsonObject(with: Data(formatted.utf8)) as? NSDictionary
            XCTAssertEqual(decoded, try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? NSDictionary)
        }
    }
}
