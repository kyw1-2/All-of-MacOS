import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.13: Paste As and Copy As recipes, Copy Path As, Hide Private Info and the
/// menu bar panel's status meters.
@MainActor
final class AOM813Tests: XCTestCase {
    private func apply(_ recipe: ClipboardRecipe, _ text: String) throws -> String {
        try ClipboardRecipeEngine.apply(recipe, to: text)
    }

    // MARK: Clipboard recipes

    func testCleanTextDropsTagsEntitiesAndHiddenCharacters() throws {
        let html = "<p>Hello&nbsp;<b>world</b></p>\r\n<p>Tom &amp; Jerry\u{200B}</p>"
        XCTAssertEqual(try apply(.cleanText, html), "Hello world\n\nTom & Jerry")
    }

    func testCleanTextKeepsComparisonsThatAreNotTags() throws {
        XCTAssertEqual(try apply(.cleanText, "if a < b and x<3 then"), "if a < b and x<3 then")
    }

    func testHiddenCharactersKeepEmojiJoiners() throws {
        let family = "👩\u{200D}👩\u{200D}👧"
        XCTAssertEqual(try apply(.hiddenCharacters, "\u{FEFF}a\u{202E}b\u{00AD}c " + family), "abc " + family)
    }

    func testCleanLinkStripsOnlyTrackers() throws {
        XCTAssertEqual(try apply(.cleanLink, "https://example.com/page?id=7&utm_source=news&fbclid=abc"),
                       "https://example.com/page?id=7")
        XCTAssertEqual(try apply(.cleanLink, "See (https://example.com/a?gclid=1)."), "See (https://example.com/a).")
        XCTAssertEqual(try apply(.cleanLink, "https://example.com/?q=swift"), "https://example.com/?q=swift")
    }

    func testMarkdownLinkUsesTheHostAndRefusesPlainText() throws {
        XCTAssertEqual(try apply(.markdownLink, " https://www.example.com/docs?utm_medium=x "),
                       "[example.com](https://www.example.com/docs)")
        XCTAssertThrowsError(try apply(.markdownLink, "not a link")) { error in
            XCTAssertEqual(error as? ClipboardRecipeError, .notALink)
        }
    }

    func testSortedLinesAreNumericCaseInsensitiveAndUnique() throws {
        XCTAssertEqual(try apply(.sortedLines, "item 10\nItem 2\nitem 10\n\napple\n"), "apple\nItem 2\nitem 10\n")
    }

    func testPrettyJSONSortsKeysAndRefusesOtherText() throws {
        XCTAssertEqual(try apply(.prettyJSON, "{\"b\":1,\"a\":\"x/y\"}"), "{\n  \"a\" : \"x/y\",\n  \"b\" : 1\n}")
        XCTAssertThrowsError(try apply(.prettyJSON, "42"))
        XCTAssertThrowsError(try apply(.prettyJSON, "{broken"))
    }

    func testRecipesRefuseHugeText() {
        let huge = String(repeating: "a", count: ClipboardRecipeEngine.maxInputBytes + 1)
        XCTAssertThrowsError(try apply(.sortedLines, huge)) { error in
            XCTAssertEqual(error as? ClipboardRecipeError, .tooLarge(limit: ClipboardRecipeEngine.maxInputBytes))
        }
    }

    func testRecipeWordsFollowTheDesignRules() {
        for recipe in ClipboardRecipe.allCases {
            XCTAssertFalse(recipe.title.contains("..."), recipe.title)
            XCTAssertFalse(recipe.title.contains(" · "), recipe.title)
            XCTAssertLessThanOrEqual(recipe.help.count, 60, recipe.help)
        }
        XCTAssertEqual(Set(ClipboardRecipe.allCases.map(\.title)).count, ClipboardRecipe.allCases.count)
    }

    // MARK: Copy Path As

    func testFileReferenceFormats() {
        let url = URL(fileURLWithPath: "/Users/me/Notes/It's here.txt")
        let home = "/Users/me"
        XCTAssertEqual(FileReferenceFormatter.string(for: url, format: .path, home: home), "/Users/me/Notes/It's here.txt")
        XCTAssertEqual(FileReferenceFormatter.string(for: url, format: .homeRelative, home: home), "~/Notes/It's here.txt")
        XCTAssertEqual(FileReferenceFormatter.string(for: url, format: .fileURL, home: home),
                       "file:///Users/me/Notes/It's%20here.txt")
        XCTAssertEqual(FileReferenceFormatter.string(for: url, format: .shellQuoted, home: home),
                       "'/Users/me/Notes/It'\\''s here.txt'")
        XCTAssertEqual(FileReferenceFormatter.string(for: url, format: .markdownLink, home: home),
                       "[It's here.txt](file:///Users/me/Notes/It's%20here.txt)")
    }

    func testHomeAbbreviationStopsAtTheFolderBoundary() {
        XCTAssertEqual(FileReferenceFormatter.abbreviate("/Users/meow/a", home: "/Users/me"), "/Users/meow/a")
        XCTAssertEqual(FileReferenceFormatter.abbreviate("/Users/me", home: "/Users/me/"), "~")
    }

    func testSeveralPathsJoinPerFormat() {
        let urls = [URL(fileURLWithPath: "/tmp/a b"), URL(fileURLWithPath: "/tmp/c")]
        XCTAssertEqual(FileReferenceFormatter.string(for: urls, format: .shellQuoted), "'/tmp/a b' '/tmp/c'")
        XCTAssertEqual(FileReferenceFormatter.string(for: urls, format: .path), "/tmp/a b\n/tmp/c")
    }

    func testCopyPathAsStatus() {
        XCTAssertEqual(CopyPathAsMenu.status(.fileURL, count: 1), "Copied as File URL")
        XCTAssertEqual(CopyPathAsMenu.status(.shellQuoted, count: 3), "Copied 3 paths quoted for Terminal")
    }

    // MARK: Hide Private Info

    private func categories(_ text: String) -> [SensitiveCategory] {
        SensitiveTextScanner.scan(text).map(\.category)
    }

    func testScannerFindsContactDetails() {
        XCTAssertEqual(categories("Write to kim@example.com or call 010-1234-5678"), [.email, .phone])
        XCTAssertEqual(categories("Office 02-123-4567"), [.phone])
        XCTAssertEqual(categories("Reach me on +1 415 555 0132"), [.phone])
    }

    func testCardsNeedAValidCheckDigit() {
        XCTAssertEqual(categories("Card 4111 1111 1111 1111"), [.paymentCard])
        XCTAssertEqual(categories("Order 4111 1111 1111 1112"), [])
    }

    func testResidentNumbersNeedARealDate() {
        XCTAssertEqual(categories("900101-1234567"), [.residentNumber])
        XCTAssertEqual(categories("901301-1234567"), [])
    }

    func testKeysAreFound() {
        // Built at run time so no key-shaped literal sits in the source.
        let apiKey = "sk" + "-" + String(repeating: "a1B2", count: 6)
        let header = "-----BEGIN " + "PRIVATE KEY-----"
        XCTAssertEqual(categories("token: " + apiKey), [.apiKey])
        XCTAssertEqual(categories(header), [.privateKey])
    }

    func testPlainProseIsLeftAlone() {
        XCTAssertEqual(categories("Version 8.13.0 shipped on 2026-12-19 with 34 ideas"), [])
    }

    func testPrivateLinesAndSummary() {
        let lines = ["Hello", "kim@example.com, lee@example.com", "010-1234-5678"]
        let found = SensitiveTextScanner.privateLines(lines)
        XCTAssertEqual(found.map(\.index), [1, 2])
        XCTAssertEqual(found.first?.categories, [.email])
        XCTAssertEqual(SensitiveTextScanner.summary([.email, .email, .phone]), "2 email addresses and 1 phone number")
        XCTAssertEqual(SensitiveTextScanner.summary([.phone, .apiKey, .email]),
                       "1 API key, 1 email address and 1 phone number")
        XCTAssertEqual(SensitiveTextScanner.summary([]), "")
    }

    // MARK: Panel status

    func testMetersWaitForTheirFirstReading() {
        let meters = AOMPanelStatus.meters(cpu: nil, memory: nil, disk: nil, battery: nil, network: "Offline")
        XCTAssertEqual(meters.map(\.id), ["cpu", "memory", "disk", "network"])
        XCTAssertEqual(meters.prefix(3).map(\.value), [AOMPanelStatus.measuring, AOMPanelStatus.measuring, AOMPanelStatus.measuring])
        XCTAssertEqual(meters[3].level, .high)
        XCTAssertEqual(meters[3].note, "No connection")
    }

    func testCPUMeterSaysItsLoad() {
        XCTAssertEqual(AOMPanelStatus.cpu(12.4).value, "12%")
        XCTAssertEqual(AOMPanelStatus.cpu(12.4).note, "Light load")
        XCTAssertEqual(AOMPanelStatus.cpu(95).level, .high)
        XCTAssertEqual(AOMPanelStatus.cpu(140).value, "100%")
        XCTAssertEqual(AOMPanelStatus.cpu(.nan).value, AOMPanelStatus.measuring)
    }

    func testMemoryLevelFollowsPressureNotShare() {
        let full = SystemStatus.Memory(used: 15, total: 16, pressureLevel: 1)
        XCTAssertEqual(AOMPanelStatus.memory(full).level, .normal)
        XCTAssertEqual(AOMPanelStatus.memory(full).note, "Normal pressure")
        let warning = SystemStatus.Memory(used: 8, total: 16, pressureLevel: 2)
        XCTAssertEqual(AOMPanelStatus.memory(warning).level, .high)
        XCTAssertEqual(AOMPanelStatus.memory(warning).value, "50%")
        XCTAssertEqual(AOMPanelStatus.memory(.init(used: 8, total: 16, pressureLevel: 4)).level, .critical)
    }

    func testDiskMeterWarnsWhenAlmostFull() {
        XCTAssertEqual(AOMPanelStatus.disk(.init(available: 50, total: 100)).level, .normal)
        XCTAssertEqual(AOMPanelStatus.disk(.init(available: 8, total: 100)).level, .high)
        XCTAssertEqual(AOMPanelStatus.disk(.init(available: 4, total: 100)).level, .critical)
        XCTAssertEqual(AOMPanelStatus.disk(.init(available: 4, total: 100)).note, "Almost full")
        XCTAssertEqual(AOMPanelStatus.disk(.init(available: 50, total: 100)).fraction ?? -1, 0.5, accuracy: 0.0001)
    }

    func testBatteryMeterNotes() {
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 76, charging: false, limit: 80)).note, "Limit 80%")
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 76, charging: true, limit: 80)).note, "Charging")
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 76, charging: false, limit: nil)).note, "On battery")
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 15, charging: false, limit: nil)).level, .high)
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 8, charging: false, limit: nil)).level, .critical)
        XCTAssertEqual(AOMPanelStatus.battery(.init(percent: 8, charging: true, limit: nil)).level, .normal)
        XCTAssertEqual(AOMPanelStatus.batterySymbol(50, charging: false), "battery.50percent")
    }

    func testMetersComeTwoARow() {
        XCTAssertEqual(AOMPanelStatus.rows(AOMPanelStatus.sample).map { $0.map(\.id) },
                       [["cpu", "memory"], ["disk", "battery"]])
        XCTAssertEqual(AOMPanelStatus.thermalNote(.nominal), nil)
        XCTAssertNotNil(AOMPanelStatus.thermalNote(.serious))
    }

    func testPanelHoldsOnlyTheDailySwitchesAndFindsWarmth() {
        let titles = AOMMenuBarPanelSearch.warmthCommands().map(\.title)
        XCTAssertTrue(titles.contains("Night Warmth (2700 K)"))
        XCTAssertTrue(titles.allSatisfy { !$0.contains("...") })
    }
}
