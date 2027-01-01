import Foundation

/// A .hwp of Hangul 2002 and later (5.0): records of a tag, a level and bytes,
/// a tree told by the levels.
struct HangulHWP {
    private let file: HangulCompoundFile
    private let isPacked: Bool

    init(_ data: Data) throws {
        file = try HangulCompoundFile(data)
        guard let head = try file.file("FileHeader"), head.starts(with: Array("HWP Document File".utf8)), head.count >= 40 else {
            throw HangulDocument.Failure.notHangul
        }
        let marks = head.le32(36)
        // A password, a document's rights, a certificate's.
        if marks & (1 << 1 | 1 << 4 | 1 << 8 | 1 << 10) != 0 { throw HangulDocument.Failure.locked }
        if marks & (1 << 2) != 0 { throw HangulDocument.Failure.forReading }
        isPacked = marks & 1 != 0
    }

    func preview() throws -> String? {
        guard let bytes = try file.file("PrvText") else { return nil }
        return String(decoding: stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { bytes.le16($0) }, as: UTF16.self)
    }

    func document(limit: Int = HangulDocument.maxUnpacked) throws -> HangulDocument {
        let folder = "BodyText/Section"
        let sections = file.paths.compactMap { path -> (Int, String)? in
            guard path.hasPrefix(folder), let index = Int(path.dropFirst(folder.count)) else { return nil }
            return (index, path)
        }.sorted { $0.0 < $1.0 }
        guard !sections.isEmpty else { throw HangulDocument.Failure.damaged }
        var document = HangulDocument(), left = limit
        var previous: Int?
        for (index, path) in sections {
            guard index != previous, var bytes = try file.file(path) else { throw HangulDocument.Failure.damaged }
            previous = index
            if isPacked { bytes = [UInt8](try HangulUnpack.inflate(Data(bytes), limit: left)) }
            guard bytes.count <= left else { throw HangulDocument.Failure.tooLarge }
            left -= bytes.count
            var reader = try HangulRecords(bytes, document: document)
            let blocks = try reader.list(0..<reader.records.count, depth: 0)
            document = reader.document
            document.blocks += blocks
        }
        return document
    }
}

enum HangulUnpack {
    static func inflate(_ data: Data, limit: Int) throws -> Data {
        do { return try ZipArchive.inflate(data, limit: Int64(limit)) } catch ZipArchive.Failure.tooLarge { throw HangulDocument.Failure.tooLarge } catch {
            throw HangulDocument.Failure.damaged
        }
    }
}

/// One section's records, read into words and tables.
struct HangulRecords {
    struct Record { let tag: Int, level: Int, bytes: Range<Int> }

    /// The tags of the published format that matter here.
    private enum Tag {
        static let paragraph = 66, text = 67, control = 71, list = 72, table = 77, ole = 84, picture = 85
    }

    let records: [Record]
    private let bytes: [UInt8]
    var document: HangulDocument

    init(_ bytes: [UInt8], document: HangulDocument) throws {
        self.bytes = bytes
        self.document = document
        var records: [Record] = [], at = 0
        while at + 4 <= bytes.count {
            let head = bytes.le32(at)
            var size = Int(head >> 20)
            at += 4
            if size == 0xFFF {
                guard at + 4 <= bytes.count else { throw HangulDocument.Failure.damaged }
                size = Int(bytes.le32(at))
                at += 4
            }
            guard at + size <= bytes.count else { throw HangulDocument.Failure.damaged }
            guard records.count < 4_000_000 else { throw HangulDocument.Failure.tooLarge }
            records.append(Record(tag: Int(head & 0x3FF), level: Int(head >> 10 & 0x3FF), bytes: at..<(at + size)))
            at += size
        }
        self.records = records
    }

    /// Past the last record under this one.
    private func end(of index: Int, in range: Range<Int>) -> Int {
        var at = index + 1
        while at < range.upperBound, records[at].level > records[index].level { at += 1 }
        return at
    }

    /// The paragraphs that stand side by side here.
    mutating func list(_ range: Range<Int>, depth: Int) throws -> [HangulDocument.Block] {
        guard depth < HangulDocument.maxDepth else { throw HangulDocument.Failure.damaged }
        var blocks: [HangulDocument.Block] = [], at = range.lowerBound
        while at < range.upperBound {
            let end = end(of: at, in: range)
            if records[at].tag == Tag.paragraph { blocks += try paragraph(at..<end, depth: depth) }
            at = end
        }
        return blocks
    }

    private mutating func paragraph(_ range: Range<Int>, depth: Int) throws -> [HangulDocument.Block] {
        let level = records[range.lowerBound].level + 1
        var text: Range<Int>?, controls: [Range<Int>] = [], at = range.lowerBound + 1
        while at < range.upperBound {
            let end = end(of: at, in: range)
            if records[at].level == level {
                if records[at].tag == Tag.text, text == nil { text = records[at].bytes }
                if records[at].tag == Tag.control { controls.append(at..<end) }
            }
            at = end
        }
        var paragraph = HangulParagraph(), waiting = controls[...]
        if let text {
            var place = text.lowerBound
            letters: while place + 2 <= text.upperBound {
                let letter = bytes.le16(place)
                switch letter {
                // One that says more in a record of its own, in the same order.
                case 1...3, 11, 12, 14...18, 21...23:
                    if let control = waiting.popFirst() { try add(control, to: &paragraph, depth: depth) }
                    place += 16
                case 4...9, 19, 20:
                    if letter == 9 { paragraph.add("\t") }
                    place += 16
                case 13: break letters
                case 10: paragraph.add("\n"); place += 2
                case 24: paragraph.add("-"); place += 2
                case 30, 31: paragraph.add(" "); place += 2
                case 0..<32: place += 2
                default: paragraph.add(letter); place += 2
                }
            }
        }
        for control in waiting { try add(control, to: &paragraph, depth: depth) }
        return paragraph.finish()
    }

    private mutating func add(_ control: Range<Int>, to paragraph: inout HangulParagraph, depth: Int) throws {
        let data = records[control.lowerBound].bytes, inside = (control.lowerBound + 1)..<control.upperBound
        guard data.count >= 4 else { return }
        let name = String(decoding: bytes[data.lowerBound..<(data.lowerBound + 4)].reversed(), as: UTF8.self)
        switch name {
        case "tbl ":
            paragraph.add(try table(inside, level: records[control.lowerBound].level + 1, depth: depth))
        case "gso ":
            paragraph.after += try boxes(inside, depth: depth)
        case "eqed":
            document.equations += 1
            paragraph.add("[equation]")
        case "fn  ", "en  ":
            document.notes.append([])
            let number = document.notes.count
            paragraph.add("[^\(number)]")
            document.notes[number - 1] = try boxes(inside, depth: depth)
        case "atno" where data.count >= 10 && (3...5).contains(bytes.le32(data.lowerBound + 4) & 0xF):
            // The number of a picture, table or equation in its caption.
            paragraph.add(String(bytes.le16(data.lowerBound + 8)))
        case "tdut" where data.count >= 6:
            // Words with small ones over them.
            let length = Int(bytes.le16(data.lowerBound + 4)), from = data.lowerBound + 6
            guard from + 2 * length <= data.upperBound else { return }
            for index in 0..<length { paragraph.add(bytes.le16(from + 2 * index)) }
        // Running heads and feet, page numbers, columns, hidden comments: how
        // the page looks, not what it says.
        default: break
        }
    }

    /// The words in shapes and notes; pictures are counted.
    private mutating func boxes(_ range: Range<Int>, depth: Int) throws -> [HangulDocument.Block] {
        var blocks: [HangulDocument.Block] = [], at = range.lowerBound
        while at < range.upperBound {
            if records[at].tag == Tag.list {
                let end = endOfList(at, in: range)
                blocks += try list((at + 1)..<end, depth: depth + 1)
                at = end
            } else {
                if records[at].tag == Tag.picture || records[at].tag == Tag.ole { document.pictures += 1 }
                at += 1
            }
        }
        return blocks
    }

    /// A list's paragraphs stand after it at its own level.
    private func endOfList(_ index: Int, in range: Range<Int>) -> Int {
        let level = records[index].level
        var at = index + 1
        while at < range.upperBound, records[at].level > level || (records[at].level == level && records[at].tag == Tag.paragraph) { at += 1 }
        return at
    }

    private mutating func table(_ range: Range<Int>, level: Int, depth: Int) throws -> HangulDocument.Table {
        var table = HangulDocument.Table(), isTold = false, at = range.lowerBound
        while at < range.upperBound {
            let record = records[at], from = record.bytes.lowerBound
            guard record.level == level, record.tag == Tag.list else {
                if record.level == level, record.tag == Tag.table, record.bytes.count >= 8 {
                    isTold = true
                    table.rows = Int(bytes.le16(from + 4))
                    table.columns = Int(bytes.le16(from + 6))
                }
                at += 1
                continue
            }
            let end = endOfList(at, in: range)
            let blocks = try list((at + 1)..<end, depth: depth + 1)
            // What stands before the table's own record is its caption.
            if !isTold {
                table.caption += blocks
            } else if record.bytes.count >= 16 {
                table.cells.append(.init(row: Int(bytes.le16(from + 10)), column: Int(bytes.le16(from + 8)),
                                         rowSpan: Int(bytes.le16(from + 14)), columnSpan: Int(bytes.le16(from + 12)), blocks: blocks))
            }
            at = end
        }
        return table
    }
}
