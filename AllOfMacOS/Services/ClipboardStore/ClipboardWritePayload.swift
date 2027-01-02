import AOMCore
import AppKit

/// Prepare data before touching the pasteboard; rich-text composition may take
/// time, but the UI and the previous clipboard remain available throughout.
enum ClipboardWritePayload {
    /// Use the same input for Paste As, its keyboard menu and Copy As preview.
    /// A table parser reads only the first table in a document; separate clips
    /// are separate documents. Line operations instead need the entire selection.
    struct Selection {
        private let texts: [String]
        private let separator: String
        let original: String

        init(_ texts: [String], separator: String) throws {
            guard !texts.isEmpty else { throw ClipboardStore.StoreError.emptySelection }
            let limit = ClipboardRecipeEngine.maxInputBytes
            guard texts.reduce(0, { $0 + $1.utf8.count }) + (texts.count - 1) * separator.utf8.count <= limit else {
                throw ClipboardRecipeError.tooLarge(limit: limit)
            }
            self.texts = texts
            self.separator = separator
            original = texts.joined(separator: separator)
        }

        func applying(_ recipe: ClipboardRewrite) throws -> String {
            let output: String
            switch recipe {
            case .builtIn(.spreadsheetCells), .builtIn(.markdownLink), .builtIn(.prettyJSON):
                output = try texts.map { try recipe.apply(to: $0) }.joined(separator: separator)
            default:
                output = try recipe.apply(to: original)
            }
            guard output.utf8.count <= ClipboardStore.maximumEntryBytes else { throw ClipboardStore.StoreError.tooLarge }
            return output
        }
    }

    /// 8.13 (Paste As): the selected text through one recipe, as plain text.
    /// Images and files have no text to rewrite, so they refuse the recipe.
    static func make(_ selected: [ClipboardEntry], recipe: ClipboardRewrite, separator: String) throws -> [[String: Data]] {
        guard !selected.isEmpty else { throw ClipboardStore.StoreError.emptySelection }
        let texts = try selected.map { entry -> String in
            guard entry.kind != .image, entry.kind != .file, entry.fileURLs.isEmpty, let text = entry.text else {
                throw ClipboardRecipeError.notText
            }
            return text
        }
        let output = try Selection(texts, separator: separator).applying(recipe)
        return [[NSPasteboard.PasteboardType.string.rawValue: Data(output.utf8)]]
    }

    static func make(_ selected: [ClipboardEntry], plainText: Bool, separator: String) throws -> [[String: Data]] {
        guard !selected.isEmpty else { throw ClipboardStore.StoreError.emptySelection }
        let limit = ClipboardStore.maximumEntryBytes
        if plainText {
            let textType = NSPasteboard.PasteboardType.string.rawValue
            let parts = selected.map { entry -> String? in
                // Remove text formatting, not image data or file references.
                guard entry.kind != .image, entry.kind != .file, !entry.hasImageRepresentation, entry.fileURLs.isEmpty
                else { return nil }
                return entry.text
            }
            if parts.allSatisfy({ $0 != nil }) {
                let text = parts.compactMap { $0 }.joined(separator: separator)
                guard text.utf8.count <= limit else { throw ClipboardStore.StoreError.tooLarge }
                return [[textType: Data(text.utf8)]]
            }
            // A mixed selection retains original non-text items and order;
            // their presence must not undo the text rule for the other rows.
            guard selected.reduce(0, { $0 + $1.byteCount }) <= 1_024 * 1_024 * 1_024 else { throw ClipboardStore.StoreError.tooLarge }
            return try zip(selected, parts).flatMap { entry, text -> [[String: Data]] in
                guard let text else { return try resolved(entry) }
                guard text.utf8.count <= limit else { throw ClipboardStore.StoreError.tooLarge }
                return [[textType: Data(text.utf8)]]
            }
        }
        if selected.count > 1 && selected.allSatisfy({ [.text, .link, .color].contains($0.kind) && $0.text != nil }) {
            let text = selected.compactMap(\.text).joined(separator: separator)
            guard text.utf8.count <= limit, selected.reduce(0, { $0 + $1.byteCount }) <= limit else {
                throw ClipboardStore.StoreError.tooLarge
            }
            var item = [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]
            // The common case needs no attributed copy of every large string.
            if selected.contains(where: { richTextData($0) != nil }) {
                let attributed = NSMutableAttributedString(string: "")
                var hasRichText = false
                var hasAttachments = false
                for (index, entry) in selected.enumerated() {
                    if index > 0 { attributed.append(NSAttributedString(string: separator)) }
                    if let (data, type) = richTextData(entry),
                       let rich = try? NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil),
                       sameText(rich.string, entry.text ?? "") {
                        attributed.append(rich); hasRichText = true
                        hasAttachments = hasAttachments || type == .rtfd
                    } else { attributed.append(NSAttributedString(string: entry.text ?? "")) }
                }
                let range = NSRange(location: 0, length: attributed.length)
                if hasRichText, let rtf = try? attributed.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]),
                   rtf.count <= limit {
                    item[NSPasteboard.PasteboardType.rtf.rawValue] = rtf
                }
                // Keep images and other attachments of RTFD sources.
                if hasAttachments, let rtfd = try? attributed.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]),
                   rtfd.count <= limit {
                    item[rtfdType] = rtfd
                }
            }
            // HTML-only sources (web pages, mail) merge as HTML. HTML import
            // needs the main thread, so the fragments are joined as text.
            if selected.contains(where: { $0.items.first?[htmlType] != nil }) {
                let html = mergedHTML(selected, separator: separator)
                if html.utf8.count <= limit { item[htmlType] = Data(html.utf8) }
            }
            return [item]
        }
        guard selected.reduce(0, { $0 + $1.byteCount }) <= 1_024 * 1_024 * 1_024 else { throw ClipboardStore.StoreError.tooLarge }
        // 7.29: payloads kept in their blobs are read back for the paste.
        return try selected.flatMap(resolved)
    }

    /// 9.3.1: a clip whose file is gone or damaged has nothing left to give.
    /// An empty copy was written for it, over what the clipboard held, and
    /// "Copied" was said.
    private static func resolved(_ entry: ClipboardEntry) throws -> [[String: Data]] {
        let items = entry.resolvedItems.filter { !$0.isEmpty }
        guard !items.isEmpty else { throw ClipboardStore.StoreError.emptySelection }
        return items
    }

    static let rtfdType = "com.apple.flat-rtfd"
    static let htmlType = NSPasteboard.PasteboardType.html.rawValue

    private static func richTextData(_ entry: ClipboardEntry) -> (Data, NSAttributedString.DocumentType)? {
        if let rtf = entry.payload(NSPasteboard.PasteboardType.rtf.rawValue) { return (rtf, .rtf) }
        if let rtfd = entry.payload(rtfdType) { return (rtfd, .rtfd) }
        return nil
    }

    /// A rich form is used only when it says the same thing as the plain text;
    /// attachment characters and edge whitespace do not count.
    static func sameText(_ rich: String, _ plain: String) -> Bool {
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return clean(rich) == clean(plain)
    }

    static func mergedHTML(_ selected: [ClipboardEntry], separator: String) -> String {
        let breakHTML = escapeHTML(separator).replacingOccurrences(of: "\n", with: "<br>")
        return selected.map { entry -> String in
            if let data = entry.payload(htmlType), let html = String(data: data, encoding: .utf8) { return html }
            return escapeHTML(entry.text ?? "").replacingOccurrences(of: "\n", with: "<br>")
        }.joined(separator: breakHTML)
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

enum AOMPlainText {
    @discardableResult
    static func write(_ text: @autoclosure () -> String) -> Bool {
        write(text(), to: .general)
    }

    static func write(_ text: String, to board: NSPasteboard) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }
}
