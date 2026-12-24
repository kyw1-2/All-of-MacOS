import Accelerate
import AOMCore
import Foundation
import NaturalLanguage
import SwiftUI

// 7.22 (DeepSeek 7.21 report §4.1.3–4): code clips are coloured, and the
// clipboard can be searched by meaning, both on this Mac.

// MARK: - Code highlighting

/// A small tokenizer for code previews: comments, strings, numbers and the
/// keywords most languages share. It colours at most the first 4,000
/// characters (the rest plain) and never parses.
enum ClipboardCodeHighlighter {
    static let limit = 4_000
    static let keywords: Set<String> = [
        "func", "let", "var", "if", "else", "for", "while", "return", "struct", "class", "enum", "import", "guard", "switch",
        "case", "default", "break", "continue", "in", "do", "try", "catch", "throw", "throws", "async", "await", "static",
        "private", "public", "protocol", "extension", "self", "nil", "true", "false", "def", "lambda", "None", "True", "False",
        "const", "function", "new", "this", "null", "undefined", "export", "from", "interface", "type", "package", "fn",
        "impl", "pub", "use", "mut", "match", "select", "where", "and", "or", "not", "elif", "with", "as", "yield",
    ]

    enum Kind: Equatable { case plain, keyword, string, comment, number }

    /// Pure: the text split into runs of one kind.
    static func tokens(_ text: String) -> [(Kind, Substring)] {
        var out: [(Kind, Substring)] = []
        var index = text.startIndex
        func push(_ kind: Kind, _ end: String.Index) {
            guard end > index else { return }
            if let last = out.last, last.0 == kind, last.1.endIndex == index {
                out[out.count - 1].1 = text[last.1.startIndex..<end]
            } else { out.append((kind, text[index..<end])) }
            index = end
        }
        while index < text.endIndex {
            let rest = text[index...]
            let c = text[index]
            if rest.hasPrefix("//") || c == "#" && (index == text.startIndex || text[text.index(before: index)].isNewline) {
                push(.comment, rest.firstIndex(where: \.isNewline) ?? text.endIndex)
            } else if rest.hasPrefix("/*") {
                push(.comment, rest.range(of: "*/").map { $0.upperBound } ?? text.endIndex)
            } else if c == "\"" || c == "'" || c == "`" {
                var end = text.index(after: index)
                while end < text.endIndex, text[end] != c, !text[end].isNewline {
                    if text[end] == "\\" { end = text.index(after: end); if end == text.endIndex { break } }
                    end = text.index(after: end)
                }
                push(.string, end < text.endIndex && text[end] == c ? text.index(after: end) : end)
            } else if c.isNumber {
                push(.number, rest.firstIndex { !($0.isNumber || $0 == "." || $0 == "x" || $0.isHexDigit || $0 == "_") } ?? text.endIndex)
            } else if c.isLetter || c == "_" {
                let end = rest.firstIndex { !($0.isLetter || $0.isNumber || $0 == "_") } ?? text.endIndex
                push(keywords.contains(String(text[index..<end])) ? .keyword : .plain, end)
            } else {
                push(.plain, text.index(after: index))
            }
        }
        return out
    }

    static func attributed(_ text: String) -> AttributedString {
        let head = String(text.prefix(limit))
        var result = AttributedString()
        for (kind, run) in tokens(head) {
            var piece = AttributedString(String(run))
            switch kind {
            case .keyword: piece.foregroundColor = AOMCodeInk.keyword.color
            case .string: piece.foregroundColor = AOMCodeInk.string.color
            case .comment: piece.foregroundColor = AOMColor.textGuide
            case .number: piece.foregroundColor = AOMCodeInk.number.color
            case .plain: break
            }
            result += piece
        }
        if text.count > limit { result += AttributedString(String(text.dropFirst(limit).prefix(2_000))) }
        return result
    }
}

// MARK: - Meaning search

/// Clipboard search by meaning: each text item's sentence embedding
/// (Apple's NaturalLanguage model, Korean or English by the item's dominant
/// language) is computed once and kept in memory; a query ranks items by
/// cosine similarity blended with the plain text match. Items that look
/// like a credential are never embedded. Nothing is stored or sent.
///
/// 7.40.1: ranking runs in the search field's background task, not on the
/// main thread (up to 5,000 items were embedded and compared there while
/// typing); one ranking at a time, under a lock, since NLEmbedding isn't
/// documented as thread-safe. A hidden secret isn't matched by its words
/// here either — the words-only branch found it, which plain search hasn't
/// done since 7.23.
final class ClipboardMeaningIndex: @unchecked Sendable {
    static let shared = ClipboardMeaningIndex()

    /// Guards the two caches; held for a whole ranking.
    private let lock = NSLock()
    /// Per item: the content revision it was read at and its vector, or nil
    /// when it has none (too short, a credential, no model for its language).
    private var vectors: [UUID: (revision: UUID, value: (language: NLLanguage, vector: [Float])?)] = [:]
    private var embeddings: [NLLanguage: NLEmbedding?] = [:]

    static let threshold = 0.35
    /// The newest items a query is compared with.
    static let compared = 5_000
    /// 7.40.1: room for every compared item. The cap was 1,500 and emptied
    /// the cache in the middle of a ranking once more items had text, so
    /// every query embedded thousands of items again. Vectors are kept in
    /// single precision (512 floats, 2 KB an item).
    static let cachedLimit = 6_000

    private func embedding(for language: NLLanguage) -> NLEmbedding? {
        if let cached = embeddings[language] { return cached }
        let made = NLEmbedding.sentenceEmbedding(for: language)
        embeddings[language] = .some(made)
        return made
    }

    static func language(of text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.korean, .english]
        recognizer.processString(String(text.prefix(500)))
        return recognizer.dominantLanguage ?? .english
    }

    /// The item's vector, from the cache while its content is unchanged.
    private func vector(for entry: ClipboardEntry, isSecret: (ClipboardEntry) -> Bool) -> (language: NLLanguage, vector: [Float])? {
        if let cached = vectors[entry.id], cached.revision == entry.contentVersion { return cached.value }
        var value: (language: NLLanguage, vector: [Float])?
        if let text = (entry.text ?? entry.recognizedText)?.trimmingCharacters(in: .whitespacesAndNewlines), text.count >= 2,
           !isSecret(entry) {
            let language = Self.language(of: text)
            if let model = embedding(for: language), let vector = model.vector(for: String(text.prefix(1_000))) {
                value = (language, Self.unit(vector))
            }
        }
        vectors[entry.id] = (entry.contentVersion, value)
        return value
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
    }

    /// A vector at length one, as they are kept (9.2): comparing two is one
    /// product then, not the length of both over again for every item.
    static func unit(_ vector: [Double]) -> [Float] {
        let length = vDSP.sumOfSquares(vector).squareRoot()
        guard length > 0 else { return [Float](repeating: 0, count: vector.count) }
        return vDSP.doubleToFloat(vDSP.divide(vector, length))
    }

    /// `cosine` of two unit vectors.
    static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return Double(vDSP.dot(a, b))
    }

    /// 9.2: the vectors, about 2 KB an item, and the language models go after
    /// five minutes without such a search, or when memory runs short. They
    /// stayed until AOM quit after a single one.
    static let idleSeconds: TimeInterval = 300
    private var release: DispatchWorkItem?
    private lazy var pressure: DispatchSourceMemoryPressure = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in self?.forget() }
        source.activate()
        return source
    }()

    func forget() {
        lock.lock(); defer { lock.unlock() }
        release?.cancel()
        release = nil
        vectors.removeAll()
        embeddings.removeAll()
    }

    /// Under the lock, with every ranking.
    private func releaseLater() {
        _ = pressure
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.forget() }
        release = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.idleSeconds, execute: work)
    }

    /// How many items have a vector at hand (tests).
    var kept: Int { lock.lock(); defer { lock.unlock() }; return vectors.count }

    /// Pure: 0.6 × meaning + 0.4 × text match.
    static func blended(cosine: Double, lexical: Bool) -> Double { 0.6 * cosine + (lexical ? 0.4 : 0) }

    /// Pure (7.40.1): whether an item matches the query's words, for both
    /// branches of `rank`. A hidden item never does, as in plain search;
    /// `hidden` is asked only when the words are there.
    static func matchesWords(_ entry: ClipboardEntry, _ words: String, hidden: (ClipboardEntry) -> Bool) -> Bool {
        entry.text?.localizedCaseInsensitiveContains(words) == true && !hidden(entry)
    }

    /// Pure: the items that have the words, in their order; nil when cancelled.
    static func byWords(_ words: String, in entries: ArraySlice<ClipboardEntry>,
                        hidden: (ClipboardEntry) -> Bool) -> [ClipboardEntry]? {
        var found: [ClipboardEntry] = []
        for (offset, entry) in entries.enumerated() {
            if offset % 64 == 0, Task.isCancelled { return nil }
            if matchesWords(entry, words, hidden: hidden) { found.append(entry) }
        }
        return found
    }

    /// `entries` ranked by meaning for `query`, best first, above the
    /// threshold, and every item that has its words; nil when the task running
    /// it was cancelled. The newest
    /// 5,000 items are compared (embedding is cached per item). `hidden`:
    /// items whose content the search must not give away (a concealed secret).
    func rank(_ query: String, in entries: [ClipboardEntry],
              hidden: (ClipboardEntry) -> Bool = { _ in false },
              isSecret: (ClipboardEntry) -> Bool = { ClipboardItemClassifier.classify($0) == .secret }) -> [ClipboardEntry]? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return entries }
        lock.lock()
        defer { releaseLater(); lock.unlock() }
        let language = Self.language(of: trimmed)
        let compared = entries.prefix(Self.compared)
        // 9.3.1: a Mac without a model for the language, as for Korean, found
        // nothing at all, not even the words as they were typed.
        guard let model = embedding(for: language), let wanted = model.vector(for: trimmed).map(Self.unit) else {
            return Self.byWords(trimmed, in: compared, hidden: hidden)
        }
        var scored: [(ClipboardEntry, Double)] = []
        for (offset, entry) in compared.enumerated() {
            if offset % 64 == 0, Task.isCancelled { return nil }
            let lexical = Self.matchesWords(entry, trimmed, hidden: hidden)
            guard let item = vector(for: entry, isSecret: isSecret), item.language == language else {
                if lexical { scored.append((entry, Self.blended(cosine: 0, lexical: true))) }
                continue
            }
            let score = Self.blended(cosine: Self.similarity(wanted, item.vector), lexical: lexical)
            // An item far from it in meaning still counts when it has the words.
            if lexical || score >= Self.threshold { scored.append((entry, score)) }
        }
        // Vectors of items no longer compared go once the cache passes its limit.
        if vectors.count > Self.cachedLimit {
            let live = Set(compared.map(\.id))
            vectors = vectors.filter { live.contains($0.key) }
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }
}
