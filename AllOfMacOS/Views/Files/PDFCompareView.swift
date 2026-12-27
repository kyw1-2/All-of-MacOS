import AOMCore
import AppKit
import PDFKit
import SwiftUI

/// 7.5 (Codex F07, PDF Expert's Compare PDFs): two PDFs side by side, each
/// scrolled on its own or linked by page number, with the sides swappable.
/// Both files are only read.
struct PDFCompareSync: Equatable {
    enum Side: Equatable { case left, right }

    /// Page counts (nil while a side is empty, locked or unreadable).
    var counts: [Side: Int] = [:]
    /// 0-based page each side shows.
    var pages: [Side: Int] = [.left: 0, .right: 0]
    /// Pages are linked with the distance they had when linking went on
    /// (Gemini 7.5 idea: a revised contract with one more cover page links
    /// its page 3 to the draft's page 2). 0 = the same page numbers.
    private(set) var offset = 0
    var linked = true {
        didSet { if linked, !oldValue { offset = (pages[.right] ?? 0) - (pages[.left] ?? 0) } }
    }

    static func other(_ side: Side) -> Side { side == .left ? .right : .left }

    /// The page on `side` that goes with `page` on the other side.
    private func counterpart(of page: Int, from side: Side) -> Int { side == .left ? page + offset : page - offset }

    /// Pure: one side went to `page`; with the pages linked the other side
    /// follows to the linked page when it has it, and stays put when it
    /// doesn't (it then says it has no such page).
    mutating func move(_ side: Side, to page: Int) {
        guard let count = counts[side], count > 0 else { return }
        pages[side] = min(max(0, page), count - 1)
        guard linked else { return }
        let other = Self.other(side)
        let target = counterpart(of: pages[side] ?? 0, from: side)
        if let otherCount = counts[other], target >= 0, target < otherCount { pages[other] = target }
    }

    /// Pure: another document on this side, at its first page or, linked, at the
    /// page that goes with the one beside it. 9.3.1: it came up at its first
    /// while the other stood at its sixth, and the two were judged as linked.
    mutating func arrive(_ side: Side, count: Int?) {
        counts[side] = count
        pages[side] = 0
        let other = Self.other(side)
        guard linked, let count, counts[other] != nil, let there = pages[other] else { return }
        let page = counterpart(of: there, from: other)
        if (0..<count).contains(page) { pages[side] = page }
    }

    /// "No page 7 here · this PDF has 5" when linked and the page that goes
    /// with the other side's is past this side's end (or before its start).
    func missingPage(on side: Side) -> String? {
        let other = Self.other(side)
        guard linked, let count = counts[side], let page = pages[other], counts[other] != nil else { return nil }
        let wanted = counterpart(of: page, from: other)
        guard wanted >= count || wanted < 0 else { return nil }
        return "No page \(wanted + 1) here · this PDF has \(count) page\(count == 1 ? "" : "s")"
    }

    /// "Linked +1": shown when the sides are linked a page apart.
    var offsetLabel: String? { linked && offset != 0 ? "Right is \(offset > 0 ? "+" : "")\(offset) page\(abs(offset) == 1 ? "" : "s")" : nil }

    /// Pure: the documents trade places, each keeping its page.
    mutating func swap() {
        let left = (counts[.left], pages[.left]), right = (counts[.right], pages[.right])
        counts[.left] = right.0; pages[.left] = right.1
        counts[.right] = left.0; pages[.right] = left.1
        offset = -offset
    }

    /// Pure: the two pages' text with spacing evened out, compared (nil when a side has no text layer).
    static func sameText(_ a: String?, _ b: String?) -> Bool? {
        func normalized(_ text: String?) -> String? {
            guard let text else { return nil }
            let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return words.isEmpty ? nil : words.precomposedStringWithCanonicalMapping
        }
        guard let x = normalized(a), let y = normalized(b) else { return nil }
        return x == y
    }
}

/// A PDF's text, page by page, read away from the main thread and kept. It has
/// a document of its own: the one on screen belongs to its view.
actor PDFPageTexts {
    private let url: URL
    private var password: String?
    private var document: PDFDocument?
    private var isOpen = false
    private var known: [Int: String?] = [:]

    init(_ url: URL, password: String? = nil) {
        self.url = url
        self.password = password
    }

    private func text(of page: Int) -> String? {
        if let text = known[page] { return text }
        if !isOpen {
            isOpen = true
            document = PDFDocument(url: url)
            if let password { document?.unlock(withPassword: password) }
            password = nil
        }
        let text = document?.page(at: page)?.string
        known.updateValue(text, forKey: page)
        return text
    }

    /// Nil when one of the two pages has no text.
    func isSame(_ page: Int, as other: PDFPageTexts, _ otherPage: Int) async -> Bool? {
        guard !Task.isCancelled else { return nil }
        return PDFCompareSync.sameText(text(of: page), await other.text(of: otherPage))
    }
}

@MainActor
final class PDFCompareModel: ObservableObject {
    struct Pane {
        var url: URL?
        var document: PDFDocument?
        var locked = false
        var problem: String?
        var texts: PDFPageTexts?
    }

    @Published private(set) var panes: [PDFCompareSync.Side: Pane] = [.left: Pane(), .right: Pane()]
    @Published var sync = PDFCompareSync() {
        didSet { if sync.pages != oldValue.pages { compareText() } }
    }
    /// What the two pages' text says, read when a page is turned to. The last
    /// answer stays until the next one is there.
    @Published private var textAnswer: TextVerdict?
    private var reading: Task<Void, Never>?

    func pane(_ side: PDFCompareSync.Side) -> Pane { panes[side] ?? Pane() }

    func open(_ url: URL, side: PDFCompareSync.Side) {
        var pane = Pane(url: url)
        do {
            let document = try PDFTools.open(url)
            pane.document = document
            pane.locked = document.isLocked
        } catch PDFTools.Failure.locked(_) {
            pane.document = PDFDocument(url: url)
            pane.locked = true
        } catch {
            pane.problem = error.localizedDescription
        }
        // 7.40.1: a side never ends blank. A PDF with no pages showed an
        // empty grey pane, and a locked one PDFKit then couldn't reopen
        // showed a password field no password could satisfy.
        pane = Self.checked(pane)
        show(pane, side: side, texts: PDFPageTexts(url))
    }

    /// Another document on this side.
    private func show(_ pane: Pane, side: PDFCompareSync.Side, texts: PDFPageTexts?) {
        var pane = pane
        let isReadable = pane.document != nil && !pane.locked
        pane.texts = isReadable ? texts : nil
        panes[side] = pane
        sync.arrive(side, count: isReadable ? pane.document?.pageCount : nil)
        if textAnswer != nil { textAnswer = nil }
        compareText()
    }

    func choose(_ side: PDFCompareSync.Side) {
        guard let url = AOMFileToolsLauncher.pick("Choose the PDF for the \(side == .left ? "left" : "right") side.", types: ["pdf"])?.first else { return }
        open(url, side: side)
    }

    /// False when the password is wrong; only that side changes.
    func unlock(_ side: PDFCompareSync.Side, password: String) -> Bool {
        guard var pane = panes[side], let document = pane.document, document.unlock(withPassword: password) else { return false }
        pane.locked = false
        show(Self.checked(pane), side: side, texts: pane.url.map { PDFPageTexts($0, password: password) })
        return true
    }

    /// 7.40.1: a pane that has something to show — pages, a password field
    /// that can open it, or a sentence saying why not.
    static func checked(_ pane: Pane) -> Pane {
        var pane = pane
        guard pane.problem == nil else { pane.document = nil; pane.locked = false; return pane }
        let name = pane.url?.lastPathComponent ?? "This PDF"
        if pane.document == nil, pane.url != nil {
            pane.locked = false
            pane.problem = PDFTools.Failure.unreadable(name).localizedDescription
        } else if let document = pane.document, !pane.locked, document.pageCount == 0 {
            pane.document = nil
            pane.problem = "“\(name)” has no pages to compare."
        }
        return pane
    }

    func swap() {
        let left = panes[.left], right = panes[.right]
        panes[.left] = right
        panes[.right] = left
        sync.swap()
    }

    func step(_ side: PDFCompareSync.Side, by delta: Int) {
        sync.move(side, to: (sync.pages[side] ?? 0) + delta)
    }

    /// 7.6 (Codex F07a): what the badge says. Linked, it judges the page that
    /// goes with the other side's (or says there is none); unlinked, it says
    /// it compares the two pages on screen.
    enum TextVerdict: Equatable { case same, differs, noMatchingPage, noText }

    var textVerdict: (verdict: TextVerdict, linked: Bool)? {
        guard pane(.left).texts != nil, pane(.right).texts != nil else { return nil }
        if sync.linked, sync.missingPage(on: .left) != nil || sync.missingPage(on: .right) != nil { return (.noMatchingPage, true) }
        return textAnswer.map { ($0, sync.linked) }
    }

    /// 9.2 (re-review 11-17): both pages were read on the main thread, twice,
    /// each time anything in the window was drawn.
    private func compareText() {
        reading?.cancel()
        guard let left = pane(.left).texts, let right = pane(.right).texts else { return }
        let pages = (left: sync.pages[.left] ?? 0, right: sync.pages[.right] ?? 0)
        reading = Task { [weak self] in
            let same = await left.isSame(pages.left, as: right, pages.right)
            guard let self, !Task.isCancelled else { return }
            let answer = same.map { $0 ? TextVerdict.same : .differs } ?? .noText
            if answer != self.textAnswer { self.textAnswer = answer }
        }
    }
}

struct PDFCompareView: View {
    @ObservedObject var model: PDFCompareModel

    var body: some View {
        AOMToolScaffold(focus: verdict?.title, detail: verdict?.detail,
                        help: "Read only: neither PDF is changed. Link Pages (⌘L) turns both sides to the same page number.",
                        helpTopic: "Compare PDFs", showsStatus: false) {
            AOMSourceWell(role: "Left", url: model.pane(.left).url, symbol: "doc.richtext") { model.choose(.left) }
                .frame(maxWidth: AOMSize.sourceWell)
            Button { model.swap() } label: { Image(systemName: "arrow.left.arrow.right") }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .help("Swap the two PDFs (⇧⌘S)")
                .accessibilityLabel("Swap the two PDFs")
            AOMSourceWell(role: "Right", url: model.pane(.right).url, symbol: "doc.richtext") { model.choose(.right) }
                .frame(maxWidth: AOMSize.sourceWell)
            Spacer(minLength: AOMSpace.x2).layoutPriority(-1)
            if let offset = model.sync.offsetLabel {
                Text(offset).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .help("Keep the page offset from when Link Pages was turned on")
            }
            Toggle(isOn: $model.sync.linked) { Label("Link Pages", systemImage: "link") }
                .toggleStyle(.button)
                .keyboardShortcut("l", modifiers: .command)
                .help("Turn both sides to the same page number (⌘L)")
        } content: {
            HStack(spacing: 0) {
                PDFComparePane(model: model, side: .left)
                Divider()
                PDFComparePane(model: model, side: .right)
            }
            .aomCard(padding: 0)
        }
    }

    /// The focal line: whether the two pages' text matches.
    private var verdict: (title: String, detail: String)? {
        guard let (result, linked) = model.textVerdict else { return nil }
        let pages = linked ? "on the linked pages" : "on the two pages shown"
        switch result {
        case .same: return ("Same text", pages)
        case .differs: return ("The text differs", pages)
        case .noMatchingPage: return ("No matching page", "on one side")
        case .noText: return nil
        }
    }
}

private struct PDFComparePane: View {
    @ObservedObject var model: PDFCompareModel
    let side: PDFCompareSync.Side
    @State private var password = ""
    @State private var wrongPassword = false

    var body: some View {
        let pane = model.pane(side)
        VStack(spacing: 0) {
            if let count = model.sync.counts[side] {
                let page = model.sync.pages[side] ?? 0
                HStack(spacing: AOMSpace.x2) {
                    Spacer()
                    Text("Page \(page + 1) of \(count)").font(AOMFont.callout).monospacedDigit()
                        .foregroundStyle(AOMColor.textGuide)
                    ControlGroup {
                        Button { model.step(side, by: -1) } label: { Label("Previous Page", systemImage: "chevron.up") }
                            .disabled(page == 0)
                        Button { model.step(side, by: 1) } label: { Label("Next Page", systemImage: "chevron.down") }
                            .disabled(page >= count - 1)
                    }
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .fixedSize()
                }
                .padding(.horizontal, AOMSpace.x3)
                .padding(.vertical, AOMSpace.x2)
                Divider()
            }
            ZStack(alignment: .top) {
                if let problem = pane.problem {
                    AOMNotice(.error, "Can't Read This PDF", detail: problem) {
                        Button("Choose Another…") { model.choose(side) }
                    }
                    .padding(AOMSpace.x4)
                } else if pane.locked {
                    VStack(spacing: AOMSpace.x3) {
                        Image(systemName: "lock.doc").font(AOMFont.pageDisplay.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                        Text("This PDF needs its password").font(AOMFont.section)
                        HStack {
                            SecureField("Password", text: $password).frame(width: 200)
                                .onSubmit(unlock)
                            Button("Unlock", action: unlock)
                        }
                        if wrongPassword { Text("That password didn't open it").font(AOMFont.caption).foregroundStyle(AOMColor.dangerText) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let document = pane.document {
                    PDFCompareKitView(document: document, page: model.sync.pages[side] ?? 0) { model.sync.move(side, to: $0) }
                        .id(ObjectIdentifier(document))
                    if let missing = model.sync.missingPage(on: side) {
                        Label(missing, systemImage: "doc.badge.ellipsis")
                            .font(AOMFont.callout)
                            .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x1)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, AOMSpace.x3)
                    }
                } else {
                    AOMEmptyState("No PDF on this side", systemImage: "doc.richtext",
                                  message: "Open one to compare it page by page.") {
                        Button("Open a PDF…") { model.choose(side) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        // Another PDF on this side (Open…, Swap Sides) starts with an empty password field.
        .onChange(of: pane.url) { _, _ in password = ""; wrongPassword = false }
    }

    private func unlock() {
        wrongPassword = !model.unlock(side, password: password)
        if !wrongPassword { password = "" }
    }
}

/// PDFKit's view, reporting the page it shows and going to the one asked.
private struct PDFCompareKitView: NSViewRepresentable {
    let document: PDFDocument
    let page: Int
    let changed: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = .underPageBackgroundColor
        context.coordinator.observe(view)
        // Setting the document reports page 1; that report isn't the user's move.
        context.coordinator.hold {
            view.document = document
            if page > 0, let target = document.page(at: page) { view.go(to: target) }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        context.coordinator.changed = changed
        guard let target = document.page(at: page) else { return }
        if let current = view.currentPage, document.index(for: current) == page { return }
        context.coordinator.hold { view.go(to: target) }
    }

    final class Coordinator: NSObject {
        var changed: (Int) -> Void
        private var moving = 0
        private var token: NSObjectProtocol?

        /// Runs a move the model asked for; page reports until the next run
        /// loop turn (PDFKit may post them late) are not passed on.
        func hold(_ move: () -> Void) {
            moving += 1
            move()
            DispatchQueue.main.async { self.moving -= 1 }
        }

        init(changed: @escaping (Int) -> Void) { self.changed = changed }

        func observe(_ view: PDFView) {
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, self.moving == 0, let view, let page = view.currentPage, let document = view.document else { return }
                let index = document.index(for: page)
                DispatchQueue.main.async { self.changed(index) }
            }
        }

        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}
