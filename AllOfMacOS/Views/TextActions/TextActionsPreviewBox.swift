import AOMCore
import SwiftUI

/// Sample selections for the page's live preview: each one brings out the
/// actions that only appear for that kind of text.
enum TextActionsPreviewSample: String, CaseIterable, Identifiable {
    case text, korean, link, email, sum, amounts, json

    var title: String {
        switch self {
        case .text: return "Text"
        case .korean: return "Korean"
        case .link: return "Link"
        case .email: return "Email"
        case .sum: return "Sum"
        case .amounts: return "Amounts"
        case .json: return "JSON"
        }
    }

    var text: String {
        switch self {
        case .text: return "The quick brown fox"
        case .korean: return "선택한 문장을 바로 번역해 보세요"
        case .link: return "github.com/apple/swift"
        case .email: return "hello@example.com"
        case .sum: return "(1280 × 3) + 64"
        case .amounts: return "커피 4,500원\n샌드위치 7,800원\n택시 11,200원"
        case .json: return #"{"city":"Seoul","time":9}"#
        }
    }

    /// A suggested effect, never permission to add this action to the bar.
    var suggestion: TextActionID {
        switch self {
        case .text: .copy
        case .korean: .translate
        case .link: .openLink
        case .email: .newEmail
        case .sum, .amounts: .calculate
        case .json: .formatJSON
        }
    }

    /// The sample that shows an action at its best.
    static func best(for id: TextActionID) -> Self {
        switch id {
        case .openLink: return .link
        case .newEmail: return .email
        case .calculate: return .sum
        case .formatJSON: return .json
        case .translate: return .korean
        default: return .text
        }
    }
}

/// The stage uses only the sample. No clipboard, paste events, external
/// apps or network requests are involved in showing the result.
enum TextActionsStage {
    static func items(settings: TextActionsSettings, sample: TextActionsPreviewSample,
                      installed: Bool, readOnly: Bool = false) -> [TextActionBarItem] {
        let traits = TextSelectionClassifier.classify(sample.text)
        let context = TextActionContext(
            editability: readOnly ? .readOnly : .editable,
            calculation: settings.isOn(.calculate) && traits.isCalculatorCandidate ? AOMCalculator.evaluate(traits.text) : nil,
            total: settings.isOn(.calculate) ? SelectionTotal.parse(traits.text) : nil,
            chatGPTInstalled: installed,
            clipboardHasContent: true)
        let actions = TextActionApplicability.actions(settings: settings, traits: traits, context: context)
        return TextActionBarItems.make(actions, traits: traits, context: context, speaking: false)
    }

    /// The edited action can be inspected while off. Never flip the
    /// preference, the service switch, or another action in the real list.
    static func preview(_ settings: TextActionsSettings, editing id: TextActionID?) -> TextActionsSettings {
        var copy = settings
        if let id { copy.setAction(id, isOn: true) }
        return copy
    }

    static func focus(in items: [TextActionBarItem], sample: TextActionsPreviewSample,
                      inspected: TextActionID?, editing: TextActionID?) -> TextActionBarItem? {
        // Don't substitute Copy if the selected action needs a different
        // selection. Offer the applicable sample instead.
        let id = inspected ?? editing ?? sample.suggestion
        return items.first { $0.id == id }
    }

    static func variants(_ item: TextActionBarItem) -> [TextTransformVariant] {
        switch item.kind {
        case .menu(let variants): return variants
        case .transform(let variant): return [variant]
        default: return []
        }
    }

    static func result(_ item: TextActionBarItem, variant: TextTransformVariant?,
                       sample: TextActionsPreviewSample, settings: TextActionsSettings = TextActionsSettings()) -> String {
        let variants = Self.variants(item)
        if let choice = variant.flatMap({ variants.contains($0) ? $0 : nil }) ?? variants.first {
            return TextActionTransforms.apply(choice, to: sample.text) ?? choice.help
        }
        switch item.kind {
        case .chip: return item.accessibilityLabel
        case .result: return item.title
        case .action:
            // Real-world effects are descriptions, never a mock confirmation
            // or a live destination. Do not interpolate a custom URL or prompt.
            switch item.id {
            case .copy: return "Would copy the selected text to the clipboard."
            case .cut: return "Would cut the selected text in an editable field."
            case .paste: return "Would replace the selection with the clipboard contents."
            case .search:
                return settings.searchEngine == .custom ? "Would search using your custom address."
                    : "Would search \(settings.searchEngine.title) for the selection."
            case .githubSearch: return "Would search GitHub for the selection."
            case .openLink: return "Would open \(sample.text) in your browser."
            case .newEmail: return "Would open a draft addressed to \(sample.text)."
            case .lookUp: return "Would look up the selection in Dictionary."
            case .translate: return "Would open the selection in \(settings.translator.title)."
            case .speak: return "Would read the selection aloud."
            case .pinToClipboard: return "Would pin the selection in Clipboard."
            case .askChatGPT: return "Would copy a prompt and open ChatGPT. You decide whether to paste it."
            case .copyWithSource: return QuoteFormatter.text(sample.text, title: "Example Page", address: "https://example.org/guide", as: settings.quoteFormat)
            default: return item.id.detail
            }
        case .menu, .transform: return item.id.detail
        }
    }
}

struct TextActionsPreviewPane: View {
    let settings: TextActionsSettings
    let selectedAction: TextActionID?
    let actionIsOn: Bool
    @Binding var sample: TextActionsPreviewSample
    @Binding var readOnly: Bool
    let edit: (TextActionID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle("Preview") {
                Toggle("Text that can’t be edited", isOn: $readOnly)
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("Try a read-only selection, as on a web page. Cut and Paste disappear and rewrites would be copied.")
                    .accessibilityLabel("Preview read-only text")
                AOMInfoButton("Try the bar on sample text. This preview never reads or changes the clipboard, opens another app or sends text.",
                              topic: "Sample Preview")
            }
            VStack(spacing: AOMSpace.x3) {
                ViewThatFits(in: .horizontal) {
                    AOMSegmented("Sample text", selection: $sample, TextActionsPreviewSample.allCases) { Text($0.title).tag($0) }
                        .labelsHidden()
                        .controlSize(.regular)
                    AOMPopUp("Sample text", selection: $sample, TextActionsPreviewSample.allCases) { Text($0.title).tag($0) }
                }
                TextActionsPreviewBox(settings: settings, sample: $sample, selectedAction: selectedAction,
                                      actionIsOn: actionIsOn, readOnly: $readOnly, edit: edit)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x3)
            .frame(maxWidth: .infinity)
            .aomCardBackground()
        }
    }
}

/// Pages at the measured width. Picking an action in the source list
/// reveals its page, including after a live resize or a names-mode change.
struct TextActionsPreviewBox: View {
    let settings: TextActionsSettings
    @Binding var sample: TextActionsPreviewSample
    let selectedAction: TextActionID?
    let actionIsOn: Bool
    @Binding var readOnly: Bool
    let edit: (TextActionID) -> Void
    @StateObject private var model = TextActionBarModel()
    @State private var inspected: TextActionID?
    @State private var variant: TextTransformVariant?
    @State private var barWidth: CGFloat = 240
    @State private var installed = false

    private var focusedItem: TextActionBarItem? {
        TextActionsStage.focus(in: model.items, sample: sample, inspected: inspected, editing: selectedAction)
    }

    var body: some View {
        let item = focusedItem
        VStack(spacing: AOMSpace.x3) {
            VStack(spacing: AOMSpace.x3) {
                if settings.position == .above { sampleBar(focused: item?.id) }
                Text(sample.text)
                    .aomText(sample == .json ? AOMFont.section.monospaced() : AOMFont.section, AOMColor.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.x1)
                    .padding(.vertical, AOMSpace.x0_5)
                    .background(AOMColor.selection.opacity(0.25), in: Rectangle())
                    .accessibilityLabel("Sample selection: \(sample.text)")
                if settings.position == .below { sampleBar(focused: item?.id) }
            }
            .frame(maxWidth: .infinity, minHeight: AOMSpace.x12 + AOMSpace.x6)
            AOMDivider()
            feedback(for: item)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("textActions.sample", [
                    "state": settings.isOn ? "on" : "off",
                    "item": item?.id.rawValue ?? "none",
                    "sample": sample.rawValue,
                    "readOnly": readOnly,
                    "enabled": item.map { $0.id == selectedAction ? actionIsOn : settings.isOn($0.id) } ?? false,
                    "localOnly": item != nil && model.submenu == nil && model.confirmation == nil
                ])
#endif
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            barWidth = min(TextActionBarMetrics.maxWidth, max(150, width - 2 * AOMSpace.x1))
        }
        .onChange(of: PreviewKey(actions: settings.enabledActions, names: settings.showsNames, sample: sample,
                                 installed: installed, readOnly: readOnly, width: barWidth, selection: selectedAction), initial: true) { previous, next in
            if previous.sample != next.sample || previous.selection != next.selection {
                inspected = nil
                variant = nil
            }
            // Narrowing the pane or showing labels only changes pagination.
            // Keep the local calculation and classification for this sample.
            let reuse = !model.items.isEmpty && previous.actions == next.actions
                && previous.sample == next.sample && previous.installed == next.installed && previous.readOnly == next.readOnly
            rebuild(reusingItems: reuse)
        }
        .aomPageLifecycle(onActivate: {
            if !PresetManager.isUIPreview { installed = TextActionPerformer.chatGPTApplicationURL() != nil }
        })
    }

    @ViewBuilder private func sampleBar(focused: TextActionID?) -> some View {
        if model.items.isEmpty {
            Label("No actions for this sample", systemImage: "character.cursor.ibeam")
                .font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                .frame(height: TextActionBarMetrics.height)
        } else {
            TextActionBarView(model: model, inWindow: true, previewSelection: focused, inspect: { item in
                inspected = item.id
                variant = nil
            })
            .accessibilityLabel("Preview of the Text Actions bar")
        }
    }

    @ViewBuilder private func feedback(for item: TextActionBarItem?) -> some View {
        if let item {
            let id = item.id
            let variants = TextActionsStage.variants(item)
            let result = TextActionsStage.result(item, variant: variant, sample: sample, settings: settings)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack {
                    Label(id.title, systemImage: id.symbol).font(AOMFont.headline)
                    if id == selectedAction, !actionIsOn {
                        Text("Off").aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                    Spacer(minLength: AOMSpace.x1)
                    if variants.count > 1, let first = variants.first {
                        AOMPopUp("Rewrite", selection: Binding(get: { variant ?? first }, set: { variant = $0 })) {
                            ForEach(variants) { Text($0.fullTitle).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if id != selectedAction {
                        Button("Edit", systemImage: "pencil") { edit(id) }
                            .controlSize(.regular)
                            .accessibilityLabel("Edit " + id.title)
                            .help("Edit " + id.title)
                    }
                }
                Text(result)
                    .font(variants.isEmpty ? AOMFont.body : AOMFont.body.monospaced())
                    .foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Preview result: \(result)")
                if !variants.isEmpty {
                    Label(readOnly ? "Would copy the result" : "Would replace the selection",
                          systemImage: readOnly ? "doc.on.doc" : "character.cursor.ibeam")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
        } else if let id = selectedAction {
            let suitable = TextActionsPreviewSample.best(for: id)
            HStack {
                Text(TextActionDetail.appearsWhen(id))
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if readOnly && (id == .cut || id == .paste) {
                    Button("Try Editable Text") { readOnly = false }
                } else if suitable != sample, id != .askChatGPT {
                    Button("Try \(suitable.title)") { sample = suitable }
                }
            }
        } else if !settings.isOn(sample.suggestion) {
            HStack {
                Text("\(sample.suggestion.title) is off.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x1)
                Button("Preview \(sample.suggestion.title)") { edit(sample.suggestion) }
                    .help("Show an example without turning on the action")
            }
        } else {
            Label(model.items.isEmpty ? "Choose another sample." : "Select a sample action to inspect it.",
                  systemImage: model.items.isEmpty ? "info.circle" : "cursorarrow.click")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct PreviewKey: Equatable {
        let actions: [TextActionID]
        let names: Bool
        let sample: TextActionsPreviewSample
        let installed: Bool
        let readOnly: Bool
        let width: CGFloat
        let selection: TextActionID?
    }

    private func rebuild(reusingItems: Bool) {
        let items = reusingItems ? model.items : TextActionsStage.items(settings: settings, sample: sample,
                                                                         installed: installed, readOnly: readOnly)
        model.set(items, showsNames: settings.showsNames, maxWidth: barWidth)
        if let inspected, !items.contains(where: { $0.id == inspected }) { self.inspected = nil }
        if let id = focusedItem?.id, let index = items.firstIndex(where: { $0.id == id }),
           let page = model.pages.firstIndex(where: { $0.contains(index) }) {
            for _ in 0..<page { model.nextPage() }
        }
    }
}
