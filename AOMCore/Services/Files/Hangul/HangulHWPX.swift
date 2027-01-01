import Foundation

/// A .hwpx (OWPML, KS X 6101): a zip of XML.
struct HangulHWPX {
    private let url: URL
    private let entries: [ZipArchive.Entry]

    init(_ url: URL) throws {
        self.url = url
        do { entries = try ZipArchive.entries(of: url) } catch is ZipArchive.Failure { throw HangulDocument.Failure.damaged }
        guard entries.contains(where: { $0.path.hasPrefix("Contents/") }) else { throw HangulDocument.Failure.notHangul }
        // Word's and other zips have no such folder; a locked document says so here.
        if let manifest = try data("META-INF/manifest.xml", limit: 4 << 20), manifest.range(of: Data("encryption-data".utf8)) != nil {
            throw HangulDocument.Failure.locked
        }
    }

    private func data(_ path: String, limit: Int) throws -> Data? {
        guard let entry = entries.first(where: { $0.path == path }) else { return nil }
        return try data(entry, limit: limit)
    }

    private func data(_ entry: ZipArchive.Entry, limit: Int) throws -> Data {
        do { return try ZipArchive.data(of: entry, in: url, limit: Int64(limit)) } catch ZipArchive.Failure.tooLarge { throw HangulDocument.Failure.tooLarge } catch is ZipArchive.Failure {
            throw HangulDocument.Failure.damaged
        }
    }

    func preview() throws -> String? {
        guard let data = try data("Preview/PrvText.txt", limit: 1 << 20) else { return nil }
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16LittleEndian)
    }

    func document() throws -> HangulDocument {
        let (head, tail) = ("Contents/section", ".xml")
        let sections = entries.compactMap { entry -> (Int, ZipArchive.Entry)? in
            guard entry.path.hasPrefix(head), entry.path.hasSuffix(tail),
                  let index = Int(entry.path.dropFirst(head.count).dropLast(tail.count)) else { return nil }
            return (index, entry)
        }.sorted { $0.0 < $1.0 }
        guard !sections.isEmpty else { throw HangulDocument.Failure.damaged }
        var document = HangulDocument(), left = HangulDocument.maxUnpacked
        var previous: Int?
        for (index, entry) in sections {
            guard index != previous else { throw HangulDocument.Failure.damaged }
            previous = index
            let xml = try data(entry, limit: left)
            left -= xml.count
            document = try HangulXML(document).read(xml)
        }
        return document
    }
}

/// A section's XML, read as it comes: a large one is never a tree in memory.
private final class HangulXML: NSObject, XMLParserDelegate {
    private enum Place { case cell, caption(ofTable: Bool), note(Int), box }

    private var document: HangulDocument
    /// The paragraphs of each list that is open, the section's own first.
    private var lists: [[HangulDocument.Block]] = [[]]
    private var paragraphs: [HangulParagraph] = []
    private var tables: [HangulDocument.Table] = []
    private var cells: [HangulDocument.Cell] = []
    private var places: [Place] = []
    /// The elements that are open, the innermost last.
    private var open: [String] = []
    /// Of elements that are open and passed over.
    private var passed = 0
    private var isText = false
    private var failure: HangulDocument.Failure?

    init(_ document: HangulDocument) { self.document = document }

    func read(_ xml: Data) throws -> HangulDocument {
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse() else { throw failure ?? .damaged }
        document.blocks += lists[0]
        return document
    }

    private func change(_ run: (inout HangulParagraph) -> Void) {
        guard !paragraphs.isEmpty else { return }
        run(&paragraphs[paragraphs.count - 1])
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard passed == 0 else { passed += 1; return }
        let parent = open.last
        open.append(name)
        func number(_ key: String, _ usual: Int = 0) -> Int { attributes[key].flatMap(Int.init).map { min(max($0, 0), 65_535) } ?? usual }
        switch name {
        case "p": paragraphs.append(HangulParagraph())
        case "t", "mainText": isText = true
        case "lineBreak": change { $0.add("\n") }
        case "tab": change { $0.add("\t") }
        case "nbSpace", "fwSpace": change { $0.add(" ") }
        case "hyphen": change { $0.add("-") }
        case "tbl": tables.append(.init(rows: number("rowCnt"), columns: number("colCnt")))
        case "tc":
            cells.append(.init())
            places.append(.cell)
        case "cellAddr" where !cells.isEmpty:
            cells[cells.count - 1].row = number("rowAddr")
            cells[cells.count - 1].column = number("colAddr")
        case "cellSpan" where !cells.isEmpty:
            cells[cells.count - 1].rowSpan = number("rowSpan", 1)
            cells[cells.count - 1].columnSpan = number("colSpan", 1)
        case "caption": places.append(.caption(ofTable: parent == "tbl"))
        case "drawText": places.append(.box)
        case "footNote", "endNote":
            document.notes.append([])
            let count = document.notes.count
            change { $0.add("[^\(count)]") }
            places.append(.note(count - 1))
        case "subList":
            guard lists.count < HangulDocument.maxDepth else {
                failure = .damaged
                return parser.abortParsing()
            }
            lists.append([])
        case "equation":
            document.equations += 1
            change { $0.add("[equation]") }
            passed = 1
        case "pic", "ole", "chart", "video": document.pictures += 1
        case "autoNum" where ["TABLE", "PICTURE", "EQUATION"].contains(attributes["numType"]):
            if let number = attributes["num"] { change { $0.add(number) } }
        // How the page looks, and comments that aren't shown.
        case "header", "footer", "hiddenComment", "secPr", "subText": passed = 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        guard isText, passed == 0 else { return }
        change { $0.add(text) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if passed > 0 { passed -= 1 }
        guard passed == 0 else { return }
        _ = open.popLast()
        switch name {
        case "p":
            guard var paragraph = paragraphs.popLast() else { return }
            lists[lists.count - 1] += paragraph.finish()
        case "t", "mainText": isText = false
        case "tbl":
            guard let table = tables.popLast() else { return }
            change { $0.add(table) }
        case "tc":
            _ = places.popLast()
            guard let cell = cells.popLast(), !tables.isEmpty else { return }
            tables[tables.count - 1].cells.append(cell)
        case "caption", "drawText", "footNote", "endNote": _ = places.popLast()
        case "subList":
            guard lists.count > 1, let blocks = lists.popLast() else { return }
            switch places.last {
            case .cell where !cells.isEmpty: cells[cells.count - 1].blocks += blocks
            case .note(let index): document.notes[index] += blocks
            // A table's caption stands before it; a picture's comes after the paragraph.
            case .caption(true) where !tables.isEmpty: tables[tables.count - 1].caption += blocks
            default: change { $0.after += blocks }
            }
        default: break
        }
    }
}
