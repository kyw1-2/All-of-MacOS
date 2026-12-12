import AOMCore
import SwiftUI

/// Sample selections for the page's live preview: each one brings out the
/// actions that only appear for that kind of text.
enum TextActionsPreviewSample: String, CaseIterable, Identifiable {
    case text, korean, link, email, sum, json

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "Text"
        case .korean: return "Korean"
        case .link: return "Link"
        case .email: return "Email"
        case .sum: return "Sum"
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
        case .json: return #"{"city":"Seoul","time":9}"#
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
                      installed: Bool) -> [TextActionBarItem] {
        let traits = TextSelectionClassifier.classify(sample.text)
        let context = TextActionContext(
            editability: .editable,
            calculation: traits.isCalculatorCandidate ? AOMCalculator.evaluate(traits.text) : nil,
            chatGPTInstalled: installed,
            clipboardHasContent: true)
        let actions = TextActionApplicability.actions(settings: settings, traits: traits, context: context)
        return TextActionBarItems.make(actions, traits: traits, context: context, speaking: false)
    }

    static func variants(_ item: TextActionBarItem) -> [TextTransformVariant] {
        switch item.kind {
        case .menu(let variants): return variants
        case .transform(let variant): return [variant]
        default: return []
        }
    }

    static func result(_ item: TextActionBarItem, variant: TextTransformVariant?,
                       sample: TextActionsPreviewSample) -> String {
        let variants = Self.variants(item)
        if let choice = variant.flatMap({ variants.contains($0) ? $0 : nil }) ?? variants.first {
            return TextActionTransforms.apply(choice, to: sample.text) ?? choice.help
        }
        switch item.kind {
        case .chip: return item.accessibilityLabel
        case .result: return item.title
        default: return item.id.detail
        }
    }
}

struct TextActionsPreviewPane: View {
    let settings: TextActionsSettings
    let selectedAction: TextActionID?
    let actionIsOn: Bool
    @Binding var sample: TextActionsPreviewSample
    let edit: (TextActionID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle("Live Preview", detail: settings.isOn ? nil : "Preview only") {
                AOMInfoButton("Choose an action on the sample bar to see its effect. Nothing is sent, copied or changed.", topic: "Live Preview")
            }
            VStack(spacing: AOMSpace.x3) {
                Picker("Sample text", selection: $sample) {
                    ForEach(TextActionsPreviewSample.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .aomSegmented()
                .controlSize(.regular)
                TextActionsPreviewBox(settings: settings, sample: sample, selectedAction: selectedAction, edit: edit)
                if let selectedAction, !actionIsOn {
                    Text("Previewing \(selectedAction.title) while it’s off.")
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textGuide)
                }
            }
            .padding(AOMSpace.x4)
            .frame(maxWidth: .infinity)
            .aomObjectCard()
        }
    }
}

/// Pages at the measured width. Picking an action in the source list
/// reveals its page, including after a live resize or a names-mode change.
struct TextActionsPreviewBox: View {
    let settings: TextActionsSettings
    let sample: TextActionsPreviewSample
    let selectedAction: TextActionID?
    let edit: (TextActionID) -> Void
    @StateObject private var model = TextActionBarModel()
    @State private var inspected: TextActionID?
    @State private var variant: TextTransformVariant?
    @State private var barWidth: CGFloat = 240
    @State private var installed = false

    var body: some View {
        VStack(spacing: AOMSpace.x3) {
            VStack(spacing: AOMSpace.x3) {
                if settings.position == .above { sampleBar }
                Text(sample.text)
                    .font(sample == .json ? AOMFont.section.monospaced() : AOMFont.section)
                    .foregroundStyle(AOMColor.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.x1)
                    .padding(.vertical, AOMSpace.x0_5)
                    .background(AOMColor.selection.opacity(0.25), in: Rectangle())
                    .accessibilityLabel("Selected text: \(sample.text)")
                if settings.position == .below { sampleBar }
            }
            .frame(maxWidth: .infinity, minHeight: 104)
            AOMDivider()
            feedback
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            barWidth = min(TextActionBarMetrics.maxWidth, max(150, width - 2 * AOMSpace.x1))
        }
        .onChange(of: PreviewKey(actions: settings.enabledActions, names: settings.showsNames, sample: sample,
                                 installed: installed, width: barWidth), initial: true) { previous, next in
            if previous.sample != next.sample { variant = nil }
            rebuild()
        }
        .onChange(of: selectedAction) { _, _ in
            inspected = nil
            variant = nil
            rebuild()
        }
        .aomPageLifecycle(onActivate: { installed = TextActionPerformer.chatGPTApplicationURL() != nil })
    }

    @ViewBuilder private var sampleBar: some View {
        if model.items.isEmpty {
            Label("No actions for this sample", systemImage: "character.cursor.ibeam")
                .font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                .frame(height: TextActionBarMetrics.height)
        } else {
            TextActionBarView(model: model, inWindow: true, previewSelection: inspected ?? selectedAction, inspect: { item in
                inspected = item.id
                variant = nil
            })
            .accessibilityLabel("Preview of the Text Actions bar")
        }
    }

    @ViewBuilder private var feedback: some View {
        if let id = inspected ?? selectedAction,
           let item = model.items.first(where: { $0.id == id }) {
            let variants = TextActionsStage.variants(item)
            let result = TextActionsStage.result(item, variant: variant, sample: sample)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack {
                    Label(id.title, systemImage: id.symbol).font(AOMFont.headline)
                    Spacer(minLength: AOMSpace.x1)
                    if variants.count > 1, let first = variants.first {
                        Picker("Rewrite", selection: Binding(get: { variant ?? first }, set: { variant = $0 })) {
                            ForEach(variants) { Text($0.fullTitle).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if id != selectedAction {
                        Button("Edit") { edit(id) }.help("Edit " + id.title)
                    }
                }
                Text(result)
                    .font(variants.isEmpty ? AOMFont.body : AOMFont.body.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Preview result: \(result)")
            }
        } else if let id = selectedAction {
            Text(TextActionDetail.appearsWhen(id))
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Label(model.items.isEmpty ? "Enable an action or choose another sample." : "Choose an action above to preview its effect.",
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
        let width: CGFloat
    }

    private func rebuild() {
        let items = TextActionsStage.items(settings: settings, sample: sample, installed: installed)
        model.set(items, showsNames: settings.showsNames, maxWidth: barWidth)
        if let inspected, !items.contains(where: { $0.id == inspected }) { self.inspected = nil }
        if let id = inspected ?? selectedAction, let index = items.firstIndex(where: { $0.id == id }),
           let page = model.pages.firstIndex(where: { $0.contains(index) }) {
            for _ in 0..<page { model.nextPage() }
        }
    }
}
