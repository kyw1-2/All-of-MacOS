import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 9.8 (Receipt Rows): a line for each scanned receipt, as it goes into the
/// spreadsheet, beside the page it was read from. What is clear needs nothing;
/// what isn't is marked, with what the page offers under it.
struct ReceiptReviewView: View {
    struct Cell: Hashable {
        let row: UUID
        let field: ReceiptField
    }

    @ObservedObject var model: ReceiptReviewModel
    let close: @MainActor () -> Void
    @AppStorage("AOMReceiptRowsHeader") private var header = false
    @FocusState private var focus: Cell?
    @State private var chosen: Cell?

    private var ready: Int { model.ready.count }
    private var included: Int { model.rows.filter { !$0.isLeftOut }.count }
    private var row: ReceiptRow? { model.rows.first { $0.id == chosen?.row } ?? model.rows.first }
    private var isDone: Bool { model.reading == nil }

    var body: some View {
        AOMToolScaffold(focus: title, detail: detail,
                        help: "Each page is one receipt. The pages are read on this Mac and nothing is kept; the scans stay in your captures.",
                        helpTopic: "Receipt Rows", showsStatus: false) {
            Toggle("Header row", isOn: $header).toggleStyle(.checkbox)
                .help("Date, Merchant, Amount, Currency above the rows")
            Spacer(minLength: AOMSpace.x2)
            Button("Save CSV…") { save() }.disabled(ready == 0)
            Button(copyTitle) { copy() }
                .aomPrimaryButton()
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(ready == 0)
                .help(ready < included ? "Only the rows without a mark (⇧⌘C)" : "Paste into Numbers, Excel or Google Sheets (⇧⌘C)")
        } content: {
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                ReceiptPage(image: page, line: line)
                    .frame(minWidth: 220, idealWidth: 320, maxWidth: 380)
                table
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 420)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: focus) { _, now in if let now { chosen = now } }
        // The first one that needs a look, once all are read.
        .onChange(of: model.reading) { _, now in if now == nil, chosen == nil { begin() } }
        .task { if isDone, chosen == nil { begin() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("receipt.rows", ["rows": model.rows.count, "ready": ready])
#endif
    }

    // MARK: What it says

    private var title: String {
        if let reading = model.reading { return "Reading Page \(reading + 1) of \(model.pages.count)" }
        return included == 1 ? "1 Receipt" : "\(included) Receipts"
    }

    private var detail: String? {
        guard isDone, included > 0 else { return nil }
        let open = included - ready
        return open == 0 ? "Ready to copy" : open == 1 ? "1 needs a look" : "\(open) need a look"
    }

    private var copyTitle: String { Self.copyTitle(ready: ready, of: included) }

    /// Pure.
    nonisolated static func copyTitle(ready: Int, of included: Int) -> String {
        if ready == included { return ready == 1 ? "Copy Row" : ready == 0 ? "Copy Rows" : "Copy \(ready) Rows" }
        return "Copy \(ready) of \(included) Rows"
    }

    /// At the first value that needs a look. The window hands its first field
    /// the keyboard as it opens, so this comes after that.
    private func begin() {
        guard let first = Self.nextDoubt(in: model.rows, after: nil) else { return }
        chosen = first
        DispatchQueue.main.async { focus = first }
    }

    /// Pure: the next field to look at, from the top again after the last.
    nonisolated static func nextDoubt(in rows: [ReceiptRow], after cell: Cell?) -> Cell? {
        let all = rows.flatMap { row in ReceiptField.allCases.map { Cell(row: row.id, field: $0) } }
        let open = Set(rows.filter { !$0.isLeftOut }.flatMap { row in row.doubts.map { Cell(row: row.id, field: $0) } })
        let start = cell.flatMap(all.firstIndex(of:)).map { $0 + 1 } ?? 0
        return (all[start...] + all[..<start]).first(where: open.contains)
    }

    // MARK: The page

    private var page: CGImage? {
        let index = row?.page ?? 0
        return model.pages.indices.contains(index) ? model.pages[index] : nil
    }

    /// Where the chosen value stands on the page.
    private var line: CGRect? {
        guard let row, let field = chosen?.field, let found = row.candidates[field] else { return nil }
        let box = (found.first { $0.value == row.values[field] } ?? found.first)?.line.box
        return box.flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: The rows

    private var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReceiptColumns(lead: { Color.clear }, date: { heading("Date") }, merchant: { heading("Merchant") },
                           amount: { heading("Amount") }, currency: { heading("Currency") })
                .padding(.bottom, AOMSpace.x1)
                .accessibilityHidden(true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.rows) { item in
                        line(of: item)
                        if item.id == (chosen?.row ?? model.rows.first?.id), !item.isLeftOut { under(item) }
                        AOMRowDivider()
                    }
                    if !isDone {
                        ProgressView().controlSize(.small).padding(AOMSpace.x3)
                    }
                }
            }
            .scrollIndicators(.aomQuiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func heading(_ word: String) -> some View {
        Text(word).aomText(AOMFont.callout, AOMColor.textGuide).padding(.horizontal, AOMSpace.x2)
    }

    private func line(of item: ReceiptRow) -> some View {
        ReceiptColumns {
            Toggle("Include page \(item.page + 1)", isOn: Binding(get: { !item.isLeftOut }, set: { model.leaveOut(item.id, !$0) }))
                .toggleStyle(.checkbox).labelsHidden()
                .help(item.isLeftOut ? "Left out" : "Page \(item.page + 1). Clear the box to leave it out.")
        } date: { cell(item, .date) } merchant: { cell(item, .merchant) } amount: { cell(item, .amount) } currency: { cell(item, .currency) }
            .opacity(item.isLeftOut ? AOMDim.off : 1)
            .padding(.vertical, AOMSpace.x1)
            .contentShape(Rectangle())
            .onTapGesture { chosen = Cell(row: item.id, field: item.doubts.first ?? .amount) }
    }

    private func cell(_ item: ReceiptRow, _ field: ReceiptField) -> some View {
        let place = Cell(row: item.id, field: field)
        return ReceiptCell(field: field, page: item.page, text: item.values[field] ?? "",
                           needsLook: item.doubts.contains(field) && !item.isLeftOut, place: place, focus: $focus,
                           set: { model.set(field, of: item.id, to: $0) },
                           submit: { text in
                               // Return says it is right as it stands.
                               model.set(field, of: item.id, to: text)
                               focus = Self.nextDoubt(in: model.rows, after: place)
                           })
            .disabled(item.isLeftOut)
    }

    /// Under the chosen row: what the page offers for the field, and what is
    /// odd about the page.
    @ViewBuilder private func under(_ item: ReceiptRow) -> some View {
        let field = chosen?.field ?? .amount
        let value = item.values[field] ?? ""
        let offered = Self.offered(item, field)
        let problem = value.isEmpty ? nil : ReceiptFields.problem(field, value)
        let words = Self.notes(item)
        if item.doubts.contains(field) || problem != nil || !words.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if let problem {
                    Label(problem, systemImage: AOMTone.warning.symbol).aomText(AOMFont.callout, AOMColor.warningText)
                } else if item.doubts.contains(field) {
                    HStack(spacing: AOMSpace.x2) {
                        Text(offered.isEmpty ? "No \(field.title.lowercased()) was found. Type it." : "Which \(field.title.lowercased())?")
                            .aomText(AOMFont.callout, AOMColor.textGuide)
                        ForEach(offered, id: \.value) { candidate in
                            Button(candidate.value) { pick(candidate.value, field, item.id) }
                                .help(candidate.line.text)
                        }
                    }
                }
                ForEach(words, id: \.self) { Text($0).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.leading, receiptLead + AOMSpace.x2)
            .padding(.bottom, AOMSpace.x3)
        }
    }

    private func pick(_ value: String, _ field: ReceiptField, _ id: UUID) {
        focus = nil
        model.set(field, of: id, to: value)
        if let next = Self.nextDoubt(in: model.rows, after: Cell(row: id, field: field)) { chosen = next }
    }

    /// Pure: each value once, no more than fit beside each other.
    nonisolated static func offered(_ row: ReceiptRow, _ field: ReceiptField) -> [ReceiptCandidate] {
        var seen = Set<String>()
        return Array((row.candidates[field] ?? []).filter { !$0.value.isEmpty && seen.insert($0.value).inserted }.prefix(field == .merchant ? 2 : 4))
    }

    nonisolated static func notes(_ row: ReceiptRow) -> [String] {
        [(ReceiptRow.Note.unreadable, "Nothing could be read on this page. Type it, or leave it out."),
         (.refund, "This one says refund or cancelled. Put a minus sign before the amount if the money came back."),
         (.several, "This page may hold more than one receipt. It becomes one row.")]
            .filter { row.notes.contains($0.0) }.map(\.1)
    }

    // MARK: Taking them along

    private func copy() {
        guard !PresetManager.isUIPreview else { return }
        let count = ready, isAll = ready == included
        guard model.copy(header: header) else {
            GestureHUD.shared.show(title: "Could Not Copy", detail: "The clipboard did not accept the rows.", kind: .failure)
            return
        }
        GestureHUD.shared.show(title: count == 1 ? "Copied 1 Row" : "Copied \(count) Rows",
                               detail: "Paste into Numbers, Excel or Google Sheets", icon: "tablecells")
        if isAll { close() }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Receipts.csv"
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        do { try model.csv(header: header).write(to: url, options: .atomic) } catch {
            GestureHUD.shared.show(title: "Couldn’t Save", detail: error.localizedDescription, kind: .failure)
        }
    }
}

/// The place of the box before a row.
private let receiptLead: CGFloat = 24

/// The columns, the same for the headings and the rows.
private struct ReceiptColumns<Lead: View, Day: View, Shop: View, Sum: View, Unit: View>: View {
    @ViewBuilder let lead: Lead
    @ViewBuilder let date: Day
    @ViewBuilder let merchant: Shop
    @ViewBuilder let amount: Sum
    @ViewBuilder let currency: Unit

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            lead.frame(width: receiptLead, height: receiptLead)
            date.frame(width: 116, alignment: .leading)
            merchant.frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
            amount.frame(width: 104, alignment: .leading)
            currency.frame(width: 76, alignment: .leading)
        }
    }
}

/// One value: plain until it is clicked, as in a spreadsheet.
private struct ReceiptCell: View {
    let field: ReceiptField
    let page: Int
    let text: String
    let needsLook: Bool
    let place: ReceiptReviewView.Cell
    let focus: FocusState<ReceiptReviewView.Cell?>.Binding
    let set: (String) -> Void
    let submit: (String) -> Void
    @State private var draft = ""

    private var isFocused: Bool { focus.wrappedValue == place }

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            TextField(field.title, text: $draft, prompt: Text(field == .currency ? "KRW" : field.title))
                .textFieldStyle(.plain)
                .labelsHidden()
                .aomText(field == .merchant ? AOMFont.body : AOMFont.body.monospacedDigit(), AOMColor.text)
                .focused(focus, equals: place)
                .onSubmit { submit(draft) }
                .accessibilityLabel("\(field.title), page \(page + 1)")
                .accessibilityHint(needsLook ? "Needs a look" : "")
            if needsLook {
                Image(systemName: AOMTone.warning.symbol).foregroundStyle(AOMTone.warning.color).imageScale(.small).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowSingle - AOMSpace.x1)
        .background(isFocused ? AOMColor.accent.opacity(0.12) : needsLook ? AOMTone.warning.wash(increasedContrast: false) : AOMColor.sunken,
                    in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .help(text)
        .onAppear { draft = text }
        // While it is typed in, the words stay as typed; the value as it is
        // kept ("11,000" as 11000) comes when the field is left.
        .onChange(of: text) { _, new in if !isFocused { draft = new } }
        .onChange(of: isFocused) { _, now in if !now { draft = text } }
        .onChange(of: draft) { _, new in if isFocused, new != text { set(new) } }
    }
}

/// The page as wide as its place, scrolled to the line that is marked.
private struct ReceiptPage: View {
    let image: CGImage?
    let line: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { place in
            if let image {
                let width = place.size.width, height = width * CGFloat(image.height) / CGFloat(max(1, image.width))
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            Image(decorative: image, scale: 1).resizable().frame(width: width, height: height)
                            if let line {
                                let top = (1 - line.maxY) * height, tall = max(12, line.height * height)
                                RoundedRectangle(cornerRadius: AOMSpace.x1, style: .continuous)
                                    .fill(AOMColor.accent.opacity(0.22))
                                    .frame(width: min(width, line.width * width + AOMSpace.x2), height: tall + AOMSpace.x1)
                                    .offset(x: max(0, line.minX * width - AOMSpace.x1), y: max(0, top - AOMSpace.x0_5))
                                VStack(spacing: 0) {
                                    Color.clear.frame(height: max(0, top))
                                    Color.clear.frame(height: tall).id("line")
                                    Spacer(minLength: 0)
                                }
                                .frame(width: width, height: height)
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: width, height: height, alignment: .topLeading)
                    }
                    .scrollIndicators(.aomQuiet)
                    .onChange(of: line) { _, now in
                        guard now != nil else { return }
                        withAnimation(reducesMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo("line", anchor: .center) }
                    }
                }
            }
        }
        .background(AOMColor.sunken)
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        .accessibilityLabel("The scanned page")
    }
}

extension AOMFileToolsLauncher {
    /// A window for each scan, so that adding pages later loses nothing typed.
    static func receiptRows(_ pages: [CGImage], rows: [ReceiptRow] = []) {
        let key = "receipts." + UUID().uuidString
        let model = ReceiptReviewModel(pages: pages, rows: rows)
        AOMToolWindows.shared.show(key, title: "Receipt Rows", size: NSSize(width: 900, height: 580),
                                   minSize: NSSize(width: 760, height: 420), autosave: "AOMReceiptRowsWindow") {
            ReceiptReviewView(model: model) { AOMToolWindows.shared.close(key) }
        }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// UI preview only: made-up receipts.
    static func receiptSample() {
        let shops: [(String, [String])] = [
            ("한빛문구 강남점", ["사업자 000-00-00000", "2026-12-24 14:32", "A4 용지            6,500", "볼펜 3자루         4,500", "합계               11,000", "신용카드           11,000"]),
            ("Blue Door Coffee", ["12/11/2026  09:14", "Latte               4.50", "Bagel               3.25", "Subtotal            7.75", "Tax                 0.70", "Total             $ 8.45"]),
            ("카페 온 (환불)", ["2026-12-26 18:05", "아메리카노         -4,500", "환불 합계          -4,500"]),
        ]
        func box(_ n: Int) -> CGRect { CGRect(x: 0.08, y: 0.86 - Double(n) * 0.085, width: 0.84, height: 0.05) }
        let pages = shops.compactMap { shop, lines in draw([shop] + lines, box: box) }
        func one(_ value: String, _ n: Int, _ shop: Int) -> ReceiptCandidate { .init(value: value, line: .init(([shops[shop].0] + shops[shop].1)[n], box: box(n))) }
        let rows = [
            ReceiptRow(page: 0, values: [.date: "2026-12-24", .merchant: "한빛문구 강남점", .amount: "11000", .currency: "KRW"],
                       candidates: [.date: [one("2026-12-24", 2, 0)], .merchant: [one("한빛문구 강남점", 0, 0)], .amount: [one("11000", 5, 0)]]),
            ReceiptRow(page: 1, values: [.merchant: "Blue Door Coffee", .amount: "8.45", .currency: "USD"],
                       candidates: [.date: [one("2026-12-11", 1, 1), one("2026-11-12", 1, 1)], .merchant: [one("Blue Door Coffee", 0, 1)], .amount: [one("8.45", 6, 1)]],
                       doubts: [.date]),
            ReceiptRow(page: 2, values: [.date: "2026-12-26", .merchant: "카페 온", .amount: "-4500", .currency: "KRW"],
                       candidates: [.date: [one("2026-12-26", 1, 2)], .merchant: [one("카페 온", 0, 2)], .amount: [one("-4500", 3, 2)]], notes: [.refund]),
        ]
        receiptRows(pages, rows: rows)
    }

    private static func draw(_ lines: [String], box: (Int) -> CGRect) -> CGImage? {
        let size = CGSize(width: 520, height: 760)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.98, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (n, line) in lines.enumerated() {
            let place = box(n)
            NSAttributedString(string: line, attributes: [.font: NSFont.monospacedSystemFont(ofSize: n == 0 ? 26 : 20, weight: n == 0 ? .bold : .regular),
                                                          .foregroundColor: NSColor(white: 0.12, alpha: 1)])
                .draw(at: CGPoint(x: place.minX * size.width, y: place.minY * size.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
#endif
}
