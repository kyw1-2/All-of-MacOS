import AOMCore
import AppKit
import SwiftUI

// AOM 7.0: Ask AI's pieces, shared by the launcher and the AI Chat window —
// a Markdown renderer that streams (headings, lists, quotes, tables and
// code blocks with a Copy button), the transcript, the model picker and
// each provider's mark.

// MARK: - Markdown

enum AOMMarkdown {
    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        /// `start`: the first item's own number.
        case list(ordered: Bool, start: Int = 1, items: [String])
        case quote(String)
        case code(language: String, text: String)
        case table(rows: [[String]])
        case rule
    }

    /// Pure: Markdown split into blocks. An unclosed code fence (the answer
    /// is still streaming) runs to the end.
    static func parse(_ text: String) -> [Block] { read(text[...]).blocks }

    /// The blocks, how many of them an empty line outside a code fence has
    /// closed, and where the text after that line starts: more text changes
    /// only what follows it.
    static func read(_ text: Substring) -> (blocks: [Block], settled: Int, rest: String.Index) {
        var settled = 0
        var rest = text.startIndex
        var blocks: [Block] = []
        var paragraph: [String] = []
        var listItems: [String] = []
        var listOrdered = false
        var listStart = 1
        var quote: [String] = []
        var table: [[String]] = []
        var code: (language: String, lines: [String])?

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        func flushList() {
            if !listItems.isEmpty {
                blocks.append(.list(ordered: listOrdered, start: listOrdered ? listStart : 1, items: listItems))
                listItems = []
            }
        }
        func flushQuote() {
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }
        func flushTable() {
            if !table.isEmpty { blocks.append(.table(rows: table)); table = [] }
        }
        func flushAll() { flushParagraph(); flushList(); flushQuote(); flushTable() }

        for piece in text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false) {
            let raw = String(Substring(piece))
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if line.hasPrefix("```"), let open = code {
                    blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
                    code = nil
                } else {
                    code?.lines.append(raw)
                }
                continue
            }
            if line.hasPrefix("```") {
                flushAll()
                code = (String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
                continue
            }
            if line.isEmpty {
                flushAll()
                // The last line may still get its words.
                if piece.endIndex < text.endIndex { (settled, rest) = (blocks.count, text.utf8.index(after: piece.endIndex)) }
                continue
            }
            if line.hasPrefix("|"), line.hasSuffix("|"), line.count > 1 {
                flushParagraph(); flushList(); flushQuote()
                let cells = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                // The |---|:--:| line under the header.
                if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { continue }
                table.append(cells)
                continue
            }
            flushTable()
            if let level = headingLevel(line) {
                flushAll()
                blocks.append(.heading(level: level, text: String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if line == "---" || line == "***" || line == "___" { flushAll(); blocks.append(.rule); continue }
            if line.hasPrefix(">") {
                flushParagraph(); flushList()
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            if let item = bullet(line) {
                flushParagraph(); flushQuote()
                if !listItems.isEmpty, listOrdered { flushList() }
                listOrdered = false
                listItems.append(item)
                continue
            }
            if let (number, item) = numbered(line) {
                flushParagraph(); flushQuote()
                if !listItems.isEmpty, !listOrdered { flushList() }
                // 9.3.1: points of its own under a step, or an empty line, end
                // the list, and the next step was "1." again.
                if listItems.isEmpty { listStart = number }
                listOrdered = true
                listItems.append(item)
                continue
            }
            // An indented line continues the list item above it.
            if !listItems.isEmpty, raw.hasPrefix("  ") {
                listItems[listItems.count - 1] += " " + line
                continue
            }
            flushList(); flushQuote()
            paragraph.append(line)
        }
        if let open = code { blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n"))) }
        flushAll()
        return (blocks, settled, rest)
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numbered(_ line: String) -> (number: Int, item: String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (Int(digits) ?? 1, String(rest.dropFirst(2)))
    }

    /// Inline Markdown (bold, italics, `code`, links), whitespace kept.
    static func inline(_ text: String) -> AttributedString {
        var string = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in string.runs where run.inlinePresentationIntent?.contains(.code) == true {
            string[run.range].font = .system(.callout, design: .monospaced)
            string[run.range].backgroundColor = AOMCraftColor.well
        }
        return string
    }
}

/// Reads an answer as it grows: what an empty line has closed is kept, and
/// only the text after it is read again (9.2, re-review 06-2: each update read
/// the whole answer from its first word).
final class AOMMarkdownReader {
    private var settled: [AOMMarkdown.Block] = []
    private var known = ""

    func blocks(of text: String) -> [AOMMarkdown.Block] {
        if !text.utf8.starts(with: known.utf8) { (settled, known) = ([], "") }
        let new = text[text.utf8.index(text.startIndex, offsetBy: known.utf8.count)...]
        let (blocks, closed, rest) = AOMMarkdown.read(new)
        if rest > new.startIndex {
            settled += blocks.prefix(closed)
            known = String(text[..<rest])
        }
        return settled + blocks.dropFirst(closed)
    }
}

struct AOMMarkdownView: View {
    let text: String
    var fontSize: CGFloat = 13.5
    var streaming = false
    @State private var reader = AOMMarkdownReader()

    var body: some View {
        let blocks = reader.blocks(of: text)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                AOMMarkdownBlockView(block: block, fontSize: fontSize, caret: streaming && index == blocks.count - 1).equatable()
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Equal to the one before it: its words aren't read for bold and links again.
private struct AOMMarkdownBlockView: View, Equatable {
    let block: AOMMarkdown.Block
    let fontSize: CGFloat
    /// The end of an answer that is still coming.
    let caret: Bool

    var body: some View {
        switch block {
        case .heading(let level, let title):
            Text(AOMMarkdown.inline(title))
                .font(.system(size: level == 1 ? fontSize + 4 : level == 2 ? fontSize + 2 : fontSize + 0.5, weight: .semibold))
                .foregroundStyle(AOMCraftColor.ink)
                .padding(.top, 2)
        case .paragraph(let body):
            paragraph(body)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Group {
                            if ordered {
                                Text("\(start + index).").font(.system(size: fontSize, weight: .medium).monospacedDigit())
                            } else {
                                // Half an x-height above the line, as a bullet stands.
                                Image(systemName: "circle.fill").font(.system(size: fontSize * 0.32))
                                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + fontSize * 0.27 }
                                    .accessibilityHidden(true)
                            }
                        }
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                        .frame(minWidth: ordered ? 18 : 10, alignment: .trailing)
                        Text(AOMMarkdown.inline(item))
                            .aomText(.system(size: fontSize), AOMCraftColor.ink)
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let body):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(AOMColor.textSecondary).frame(width: 3)
                Text(AOMMarkdown.inline(body))
                    .aomText(.system(size: fontSize), AOMCraftColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let language, let body):
            AOMCodeBlock(language: language, code: body)
        case .table(let rows):
            AOMMarkdownTable(rows: rows, fontSize: fontSize)
        case .rule:
            Rectangle().fill(AOMCraftColor.hairline).frame(height: 1).padding(.vertical, 2)
        }
    }

    private func paragraph(_ body: String) -> some View {
        var string = AOMMarkdown.inline(body)
        if caret {
            var mark = AttributedString(" ▍")
            mark.foregroundColor = Color.accentColor
            string += mark
        }
        return Text(string)
            .aomText(.system(size: fontSize), AOMCraftColor.ink)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// VoiceOver hears what the checkmark shows.
@MainActor
private func announceCopied() {
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                         userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
}

private struct AOMCodeBlock: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.isEmpty ? "code" : language)
                    .aomText(.system(.callout, design: .monospaced).weight(.medium), AOMCraftColor.inkSecondary)
                Spacer()
                Button {
                    copied = AOMPlainText.write(code)
                    if copied { announceCopied() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .aomText(AOMFont.caption.weight(.medium), copied ? AOMColor.successText : AOMCraftColor.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("Copy the code")
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            Rectangle().fill(AOMCraftColor.hairline).frame(height: 0.5)
            ScrollView(.horizontal) {
                Text(code)
                    .aomText(.system(.callout, design: .monospaced), AOMCraftColor.ink)
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(10)
            }.scrollIndicators(.never)
        }
        .background(AOMCraftColor.codeWell, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
            .strokeBorder(AOMCraftColor.hairline, lineWidth: 0.5))
    }
}

private struct AOMMarkdownTable: View {
    let rows: [[String]]
    let fontSize: CGFloat

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            Text(AOMMarkdown.inline(column < row.count ? row[column] : ""))
                                .font(.system(size: fontSize - 1, weight: index == 0 ? .semibold : .regular))
                                .foregroundStyle(index == 0 ? AOMCraftColor.ink : AOMCraftColor.ink.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if index == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(10)
        }.scrollIndicators(.never)
        .background(AOMCraftColor.well, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }
}

// MARK: - Provider marks

extension AOMAIProvider {
    var ink: AOMInk {
        switch self {
        case .apple: return AOMProviderInk.apple
        case .anthropic, .claudeCode: return AOMProviderInk.anthropic
        case .localProxy: return AOMProviderInk.localProxy
        case .openAI, .codex: return AOMProviderInk.openAI
        case .deepSeek: return AOMProviderInk.deepSeek
        case .ollama: return AOMProviderInk.ollama
        case .deepSeekHarness: return AOMProviderInk.harness
        }
    }

    /// Each provider's tint (not a logo).
    var tint: Color { ink.color }

    /// The symbol, falling back when this macOS lacks it.
    var resolvedSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : fallbackSymbol
    }
}

struct AOMAIProviderGlyph: View {
    let provider: AOMAIProvider
    var size: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMIconTile.radius(size), style: .continuous)
        Image(systemName: provider.resolvedSymbol)
            .aomText(.system(size: size * 0.5, weight: .semibold), .white)
            .frame(width: size, height: size)
            .background(provider.tint, in: shape)
            .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

// MARK: - Model picker

/// The accessory at the right of the search field on Ask AI (Raycast's
/// model dropdown): ready models first, the rest say what they need.
struct AOMAIModelMenu: View {
    /// Not observed: the list, which looks for each provider's app, is made
    /// for a new model, not for each word of an answer.
    let chat: PaletteAIChat
    let model: AOMAIModelRef
    @State private var refresh = 0

    var body: some View {
        Menu {
            ForEach(AOMAIConfig.pickerModels(), id: \.provider) { group in
                Section(group.ready ? group.provider.title : "\(group.provider.title) — \(setupHint(group.provider))") {
                    ForEach(group.models) { option in
                        let ref = AOMAIModelRef(provider: group.provider, model: option.id)
                        Button {
                            chat.model = ref
                        } label: {
                            if ref == model {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                        .disabled(!group.ready)
                    }
                }
            }
            Divider()
            Button("AI Settings…") { AOMSettingsLink.open(.ai) }
        } label: {
            HStack(spacing: 6) {
                AOMAIProviderGlyph(provider: model.provider, size: 16)
                Text(model.title)
                    .aomText(AOMFont.callout.weight(.medium), AOMCraftColor.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .aomText(AOMFont.badge.weight(.semibold), AOMCraftColor.inkSecondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(AOMCraftColor.well, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMCraftColor.hairline, lineWidth: 0.5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Model (⌘P lists them all, ⇥ goes to the next)")
        .accessibilityLabel("Model: \(model.title)")
        .id(refresh)
        .onReceive(NotificationCenter.default.publisher(for: AOMAIConfig.didChange)) { _ in refresh &+= 1 }
    }

    private func setupHint(_ provider: AOMAIProvider) -> String {
        switch provider {
        case .apple: return "unavailable"
        case .anthropic, .openAI, .deepSeek: return "add a key in Settings"
        case .localProxy: return "not running"
        case .ollama: return "not running"
        case .claudeCode, .codex, .deepSeekHarness: return "not installed"
        }
    }
}

// MARK: - Transcript

/// The conversation: each question in a quiet chip, its answer rendered as
/// Markdown under the model that wrote it, errors in a red card; follows
/// the newest line while it streams.
struct AOMAITranscriptView: View {
    @ObservedObject var chat: PaletteAIChat
    var fontSize: CGFloat = 13.5
    var horizontalPadding: CGFloat = 18
    var onCopy: ((String) -> Void)? = nil
    /// The newest line is kept in view.
    @State private var follows = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { AOMOverlayScrollers {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(chat.messages) { message in
                        AOMAIMessageView(message: message, model: chat.model, isStreaming: chat.isRunning && message.id == chat.messages.last?.id,
                                         fontSize: fontSize, onCopy: onCopy).equatable()
                    }
                    Color.clear.frame(height: 1).id("ai.bottom")
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }}
            .modifier(AOMFollowsTheEnd(follows: $follows))
            .onChange(of: chat.messages.last?.text.utf8.count) { _, _ in
                if follows { proxy.scrollTo("ai.bottom", anchor: .bottom) }
            }
            .onChange(of: chat.messages.count) { _, _ in
                follows = true
                proxy.scrollTo("ai.bottom", anchor: .bottom)
            }
            .onAppear { proxy.scrollTo("ai.bottom", anchor: .bottom) }
        }
    }
}

/// 9.3.1: scrolling up while an answer is written stays there; each new word
/// pulled the text back to the end, some fourteen times a second. Back at the
/// end, or with the next question, the newest line is followed again. macOS 14
/// can't tell who scrolls, and always follows.
private struct AOMFollowsTheEnd: ViewModifier {
    @Binding var follows: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollPhaseChange { old, new, context in
                if Self.isByHand(new) {
                    follows = false
                } else if new == .idle, Self.isByHand(old) {
                    follows = context.geometry.contentSize.height - context.geometry.visibleRect.maxY < 60
                }
            }
        } else {
            content
        }
    }

    /// `scrollTo` has a phase of its own.
    @available(macOS 15.0, *)
    private static func isByHand(_ phase: ScrollPhase) -> Bool {
        phase == .tracking || phase == .interacting || phase == .decelerating
    }
}

/// One question or answer. The earlier ones stay as they are drawn while the
/// last one grows.
private struct AOMAIMessageView: View, Equatable {
    let message: PaletteAIChat.Message
    /// The model chosen now, for an answer saved without its own.
    let model: AOMAIModelRef
    let isStreaming: Bool
    let fontSize: CGFloat
    let onCopy: ((String) -> Void)?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.model == rhs.model && lhs.isStreaming == rhs.isStreaming && lhs.fontSize == rhs.fontSize
    }

    var body: some View {
        switch message.role {
        case .user:
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "person.crop.circle.fill")
                    .aomText(AOMFont.pageTitle.weight(.regular), AOMColor.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.text)
                        .aomText(.system(size: fontSize, weight: .semibold), AOMCraftColor.ink)
                        .lineLimit(6)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    // 7.3: what this question was allowed to read.
                    if let scope = message.scopeSummary {
                        Label(scope, systemImage: "tray.full")
                            .aomText(AOMFont.caption, AOMCraftColor.inkSecondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(AOMCraftColor.well, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You: \(message.text)" + (message.scopeSummary.map { ". Records: \($0)" } ?? ""))
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    AOMAIProviderGlyph(provider: message.provider ?? model.provider, size: 16)
                    Text(message.model ?? model.title)
                        .aomText(AOMFont.caption.weight(.semibold), AOMCraftColor.inkSecondary)
                    if isStreaming {
                        ProgressView().controlSize(.mini)
                    }
                    Spacer(minLength: 0)
                    if !message.text.isEmpty, !isStreaming {
                        AOMAnswerCopyButton(text: message.text, onCopy: onCopy)
                    }
                }
                if message.text.isEmpty {
                    AOMThinkingDots(label: message.thinking ? "Thinking…" : "Writing…")
                } else {
                    AOMMarkdownView(text: message.text, fontSize: fontSize, streaming: isStreaming)
                }
                if let notice = message.notice {
                    Label(notice, systemImage: "info.circle")
                        .aomText(AOMFont.caption, AOMCraftColor.inkSecondary)
                }
                if let receipt = message.receipt, !isStreaming || !receipt.used.isEmpty {
                    AOMAIReceiptLine(receipt: receipt)
                }
            }
            .padding(.leading, 2)
        case .error:
            Label {
                Text(message.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .aomText(AOMFont.callout, AOMColor.dangerText)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AOMColor.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        }
    }
}

/// 9.3.1: a checkmark where it was pressed. In the AI Chat window nothing said
/// that the answer was copied.
private struct AOMAnswerCopyButton: View {
    let text: String
    let onCopy: ((String) -> Void)?
    @State private var copied = false

    var body: some View {
        Button {
            if let onCopy {
                onCopy(text)
                copied = true
            } else {
                copied = AOMPlainText.write(text)
                if copied { announceCopied() }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(AOMFont.caption.weight(.medium))
                .foregroundStyle(copied ? AOMColor.successText : AOMColor.textSecondary)
                .frame(width: 22, height: 20)
        }
        .buttonStyle(.plain)
        .aomCalmHover(radius: AOMRadius.control)
        .help(copied ? "Copied" : "Copy this answer")
        .accessibilityLabel(copied ? "Copied" : "Copy this answer")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = false }
        }
    }
}

/// Three dots that pulse while the first word is on its way (still with
/// Reduce Motion).
struct AOMThinkingDots: View {
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 0.12, paused: reduceMotion)) { context in
                let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.32) % 3
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(AOMCraftColor.inkSecondary)
                            .frame(width: 5, height: 5)
                            .opacity(reduceMotion ? 0.6 : (index == phase ? 1 : 0.3))
                    }
                }
            }
            Text(label)
                .aomText(AOMFont.callout, AOMCraftColor.inkSecondary)
        }
        .accessibilityLabel(label)
    }
}

/// Ask AI before the first question: the model in use, what it is, and
/// what it needs if it can't answer yet.
struct AOMAIHomeHeader: View {
    @ObservedObject var chat: PaletteAIChat
    let frontApp: String?

    var body: some View {
        let provider = chat.model.provider
        let ready = AOMAIConfig.isReady(provider)
        HStack(alignment: .center, spacing: 12) {
            AOMAIProviderGlyph(provider: provider, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text("Ask \(chat.model.title)")
                    .aomText(AOMFont.section, AOMCraftColor.ink)
                Text(ready ? detail(provider) : needs(provider))
                    .aomText(AOMFont.callout, ready ? AOMCraftColor.inkSecondary : AOMColor.warningText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !ready {
                Button("Set Up…") { AOMSettingsLink.open(AOMSettingsLink.aiProviders) }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(provider.tint.opacity(0.06))
    }

    private func detail(_ provider: AOMAIProvider) -> String {
        let paste = "↩ pastes into \(frontApp ?? "the app you were in")"
        switch provider {
        case .apple: return "On this Mac — private, no key. \(paste) · ⌘P models"
        case .anthropic: return "Streams from Anthropic with your API key. \(paste) · ⌘P models"
        case .localProxy: return "Through your local router (\(AOMAIConfig.baseURL(for: .localProxy))). \(paste)"
        case .openAI, .deepSeek: return "Streams from \(provider.title) with your API key. \(paste) · ⌘P models"
        // 9.6.2: an address elsewhere or a cloud model isn't "local".
        case .ollama: return "\(chat.egress.leavesMac ? chat.egress.label(.ollama) : "On this Mac"), through Ollama. \(paste)"
        case .claudeCode: return "Your Claude subscription through Claude Code, read-only and kept warm. ⌘J continues in Terminal."
        case .codex: return "Your ChatGPT plan through Codex, read-only. ⌘J continues in Terminal."
        case .deepSeekHarness: return "Your DeepSeek Harness, read-only: it reads files and runs read-only commands to answer. ⌘J opens the app."
        }
    }

    private func needs(_ provider: AOMAIProvider) -> String {
        switch provider {
        case .apple: return AOMAppleIntelligence.status + ". ⌘P picks another model."
        case .anthropic, .openAI, .deepSeek: return "Add your \(provider.title) API key in Settings › AI, or ⌘P for another model."
        case .localProxy: return "Nothing answers at \(AOMAIConfig.baseURL(for: .localProxy)). ⌘P picks another model."
        case .ollama: return "Start Ollama, then fetch its models in Settings › AI."
        case .claudeCode, .codex, .deepSeekHarness: return "\(provider.title) isn't installed on this Mac. ⌘P picks another model."
        }
    }
}

/// 7.3 (Codex 7.2.3 report, "AI 자료 영수증"): under an answer, where the
/// question went, what it was allowed to read and what was read. A
/// symbol and words, never colour alone, say that it left this Mac.
struct AOMAIReceiptLine: View {
    let receipt: AOMAIReceipt
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: receipt.mayHaveLeftMac ? "arrow.up.forward.circle" : "lock.circle")
                    .accessibilityHidden(true)
                Text(expanded ? receipt.line : short)
                    .lineLimit(expanded ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: expanded)
                    .multilineTextAlignment(.leading)
            }
            .aomText(AOMFont.caption, AOMCraftColor.inkSecondary)
        }
        .buttonStyle(.plain)
        .help(receipt.line)
        .accessibilityLabel(receipt.line)
        .accessibilityHint(expanded ? "Shows less" : "Shows what was shared")
    }

    private var short: String {
        var parts = [receipt.destination]
        if receipt.allowed == "Nothing" { parts.append("No records") }
        else { parts.append(receipt.used.isEmpty ? "Nothing read" : "Read \(receipt.used.count) source\(receipt.used.count == 1 ? "" : "s")") }
        if let attached = receipt.attached, !attached.isEmpty { parts.append(attached.joined(separator: ", ")) }
        else if receipt.clipboardAttached { parts.append("Clipboard") }
        // 7.36 (UX-10): earlier turns join what was read, so three parts say all.
        if receipt.earlierTurns > 0, parts.count > 1 { parts[1] += " and \(receipt.earlierTurns) earlier" }
        return parts.aomMetaLine()
    }
}
