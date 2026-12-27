import AOMCore
import AppKit
import SwiftUI

/// 9.8 (Copy with Source): copied at once when the source is certain; asked
/// for in one small window when it isn't.
@MainActor
enum CopyWithSource {
    /// Only what is said to need nothing more is copied without a look.
    nonisolated static func isCertain(_ source: QuoteSource?) -> Bool {
        guard let source else { return false }
        return source.whole == nil && !source.title.isEmpty
    }

    static func run(_ selection: TextSelection, as format: QuoteFormat, completion: @escaping (TextActionPerformer.Outcome) -> Void) {
        Task {
            let source = await QuoteSourceResolver.source(of: selection)
            guard let source, isCertain(source) else {
                completion(.done)
                ask(selection.text, source: source, as: format)
                return
            }
            let text = QuoteFormatter.text(selection.text, title: source.title, address: source.address, as: format)
            completion(TextActionPasteboard.copy(text) ? .confirmed("Copied with Source")
                       : .failed(title: "Could Not Copy", detail: "The clipboard did not accept the text."))
        }
    }

    static func ask(_ text: String, source: QuoteSource?, as format: QuoteFormat) {
        AOMToolWindows.shared.close(CopyWithSourceView.window)
        AOMToolWindows.shared.show(CopyWithSourceView.window, title: "Copy with Source", size: NSSize(width: 460, height: 380),
                                   minSize: NSSize(width: 420, height: 340), autosave: "AOMCopyWithSourceWindow") {
            CopyWithSourceView(text: text, source: source, format: format) { AOMToolWindows.shared.close(CopyWithSourceView.window) }
        }
    }
}

struct CopyWithSourceView: View {
    static let window = "copy-with-source"

    let text: String
    let source: QuoteSource?
    let close: @MainActor () -> Void
    @State private var title: String
    @State private var address: String
    @State private var isWhole = false
    @State private var format: QuoteFormat
    @FocusState private var field: Field?

    private enum Field { case title, address }

    init(text: String, source: QuoteSource?, format: QuoteFormat, close: @escaping @MainActor () -> Void) {
        self.text = text
        self.source = source
        self.close = close
        _title = State(initialValue: source?.title ?? "")
        _address = State(initialValue: source?.address ?? "")
        _format = State(initialValue: format)
    }

    private var typed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isWrong: Bool { !typed.isEmpty && !QuoteFormatter.isAddress(typed) }
    private var hasSource: Bool { !typed.isEmpty || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var result: String { QuoteFormatter.text(text, title: title, address: typed, as: format) }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Grid(alignment: .leading, horizontalSpacing: AOMSpace.x3, verticalSpacing: AOMSpace.x3) {
                GridRow {
                    Text("Title").aomText(AOMFont.body, AOMColor.text)
                    TextField("Title", text: $title, prompt: Text("Name of the page or document"))
                        .labelsHidden().focused($field, equals: .title)
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text("Address").aomText(AOMFont.body, AOMColor.text)
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        TextField("Address", text: $address, prompt: Text("https://… (optional)"))
                            .labelsHidden().focused($field, equals: .address)
                        if isWrong { Text("Not a web address").aomText(AOMFont.callout, AOMColor.warningText) }
                        if let whole = source?.whole {
                            Toggle("Keep the part after “?” or “#”", isOn: $isWhole)
                                .toggleStyle(.checkbox)
                                .help("Left out as it can hold a search or a sign-in")
                                .onChange(of: isWhole) { _, now in address = now ? whole : source?.address ?? "" }
                        }
                    }
                }
                GridRow {
                    Text("Copy as").aomText(AOMFont.body, AOMColor.text)
                    AOMSegmented("Copy as", selection: $format) {
                        ForEach(QuoteFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .textFieldStyle(.roundedBorder)
            ScrollView {
                Text(result).aomText(AOMFont.body, AOMColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
            }
            .scrollIndicators(.aomQuiet)
            .frame(maxHeight: .infinity)
            .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .accessibilityLabel("What is copied")
            HStack(spacing: AOMSpace.x2) {
                Button("Copy Text Only") { copy(text, said: "Copied") }.help("Without a source")
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Copy") { copy(result, said: "Copied with Source") }
                    .aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasSource || isWrong)
            }
            .controlSize(.large)
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: 420, minHeight: 340)
        .onAppear { field = title.isEmpty ? .title : nil }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("quote.source", ["hasWhole": source?.whole != nil])
#endif
    }

    private func copy(_ text: String, said: String) {
        guard !PresetManager.isUIPreview else { return }
        if TextActionPasteboard.copy(text) {
            close()
            GestureHUD.shared.show(title: said, icon: "quote.opening")
        } else {
            GestureHUD.shared.show(title: "Could Not Copy", detail: "The clipboard did not accept the text.", kind: .failure)
        }
    }
}
