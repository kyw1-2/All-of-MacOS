import AOMCore
import SwiftUI

/// 9.4 (U13): an automation as one sentence. "With 3 Finger Swipe Left in every
/// app, if the front app is Finder, then Move Window Left and Show HUD,
/// otherwise Maximize Window."
enum AutomationSentence {
    enum Kind: Equatable {
        case words, input, scope
        case step(UUID)
    }

    struct Part: Equatable {
        var kind: Kind
        var text: String
        /// A comma or the full stop.
        var mark = ""
    }

    /// More would be a paragraph, not a sentence.
    static let mostSteps = 5

    static func parts(_ trigger: Trigger, scope: String) -> [Part] {
        var parts = [words("With"), Part(kind: .input, text: trigger.aomInputWords), words("in"), Part(kind: .scope, text: scope, mark: ",")]
        let steps = trigger.actions.filter(\.isEnabled)
        guard !steps.isEmpty else { return parts + [words("nothing happens yet", ".")] }
        var budget = mostSteps
        parts += list(steps, budget: &budget)
        let left = ActionTree.rows(trigger.actions).filter(\.action.isEnabled).count - mostSteps
        if budget <= 0, left > 0 {
            mark(&parts, ",")
            parts.append(words("and \(left) more step\(left == 1 ? "" : "s")"))
        }
        mark(&parts, ".")
        return parts
    }

    static func text(_ parts: [Part]) -> String { parts.map { $0.text + $0.mark }.joined(separator: " ") }

    private static func words(_ text: String, _ mark: String = "") -> Part { Part(kind: .words, text: text, mark: mark) }

    private static func mark(_ parts: inout [Part], _ mark: String) {
        guard !parts.isEmpty else { return }
        parts[parts.count - 1].mark = mark
    }

    /// "A, B and C".
    private static func list(_ steps: [TriggerAction], budget: inout Int) -> [Part] {
        var said: [[Part]] = []
        for step in steps where step.isEnabled {
            guard budget > 0 else { break }
            let one = say(step, budget: &budget)
            if !one.isEmpty { said.append(one) }
        }
        var parts: [Part] = []
        for (index, one) in said.enumerated() {
            if index > 0 {
                // A clause ends with a comma of its own.
                let isLast = index == said.count - 1, isClause = said[index - 1].count > 1 || one.count > 1
                if !isLast || isClause { mark(&parts, ",") }
                if isLast { parts.append(words("and")) }
            }
            parts += one
        }
        return parts
    }

    private static func say(_ step: TriggerAction, budget: inout Int) -> [Part] {
        budget -= 1
        let p = step.parameters, then = p.children ?? [], other = p.elseChildren ?? []
        let hasName = p.label?.trimmingCharacters(in: .whitespaces).isEmpty == false
        func itself(_ text: String) -> Part { Part(kind: .step(step.id), text: text) }
        switch step.actionType {
        case .ifElse:
            var parts = [words("if"), itself(hasName ? step.displayName : condition(p))]
            let yes = list(then, budget: &budget), no = list(other, budget: &budget)
            mark(&parts, ",")
            parts += yes.isEmpty ? [words("then nothing")] : [words("then")] + yes
            if !no.isEmpty {
                mark(&parts, ",")
                parts += [words("otherwise")] + no
            }
            return parts
        case .repeatLoop:
            let inside = list(then, budget: &budget), times = max(0, p.loopCount ?? 2)
            return inside.isEmpty ? [itself(step.displayName)] : [itself(times == 1 ? "once" : "\(times) times")] + inside
        case .cycleActions:
            let inside = list(then, budget: &budget)
            return inside.isEmpty ? [itself(step.displayName)] : [itself("in turn")] + inside
        case .toggleOnOff:
            let yes = list(then, budget: &budget), no = list(other, budget: &budget)
            guard !yes.isEmpty else { return [itself(step.displayName)] }
            var parts = [itself("the first time")] + yes
            if !no.isEmpty {
                mark(&parts, ",")
                parts += [words("the next time")] + no
            }
            return parts
        case .actionGroup where !hasName:
            let inside = list(then, budget: &budget)
            return inside.isEmpty ? [itself(step.displayName)] : inside
        case .wait where !hasName:
            let ms = p.waitMs ?? 250
            return [itself(ms < 1_000 ? "wait \(ms) ms" : "wait \((Double(ms) / 1_000).formatted(.number.precision(.fractionLength(0...1)))) s")]
        default: return [itself(step.displayName)]
        }
    }

    /// "the front app is Finder".
    static func condition(_ p: ActionParameters) -> String {
        let kind = p.conditionKind ?? "variable", id = p.conditionOperator ?? "equals"
        var value = p.conditionValue ?? ""
        let what: String
        switch kind {
        case "app":
            what = "the front app"
            if !value.isEmpty { value = AOMAppDisplayName.name(value) }
        case "appName": what = "the front app"
        case "window": what = "the window's title"
        case "mouseX": what = "the pointer's place across"
        case "mouseY": what = "the pointer's place from the top"
        case "clipboard": what = "the clipboard"
        default: what = p.variableName.flatMap { $0.isEmpty ? nil : "“\($0)”" } ?? "a variable"
        }
        let verb = switch id {
        case "equals": "is"
        case "notEquals": "is not"
        case "like": "is like"
        default: WorkflowBranchCondition.operators.first { $0.id == id }?.title ?? "is"
        }
        guard !value.isEmpty else { return "\(what) \(verb) empty" }
        let isPlain = kind == "app" || kind == "appName" || Double(value) != nil
        return "\(what) \(verb) \(isPlain ? value : "“\(value.count > 24 ? value.prefix(24) + "…" : value)”")"
    }
}

extension String {
    /// "Every app" inside a sentence; a name stays as it is.
    var aomInSentence: String { ["Every app", "App group"].contains(self) ? prefix(1).lowercased() + dropFirst() : self }
}

extension Trigger {
    /// "⌥⌘F", "⌘ 3 Finger Swipe Left", "Double-click".
    var aomInputWords: String { requiredModifiers == nil ? input.displayName : "\(modifierLabel) \(input.displayName)" }
}

/// A sentence whose words open what they name: an automation, a folder rule.
struct AutomationSentenceView<Scopes: View>: View {
    let parts: [AutomationSentence.Part]
    var stepHelp = "Open this step"
    var editInput: () -> Void = {}
    let open: (UUID) -> Void
    @ViewBuilder let scopes: Scopes

    /// Words wrap one by one; what can be clicked stays together.
    private struct Piece: Identifiable {
        let id: Int
        let part: AutomationSentence.Part
    }

    private var pieces: [Piece] {
        parts.flatMap { part -> [AutomationSentence.Part] in
            guard part.kind == .words else { return [part] }
            let words = part.text.split(separator: " ").map(String.init)
            return words.enumerated().map { .init(kind: .words, text: $1, mark: $0 == words.count - 1 ? part.mark : "") }
        }
        .enumerated().map { Piece(id: $0, part: $1) }
    }

    var body: some View {
        AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
            ForEach(pieces) { piece($0.part) }
        }
        .font(AOMFont.sentence)
        .contextMenu {
            Button("Copy Sentence") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(AutomationSentence.text(parts), forType: .string)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AutomationSentence.text(parts))
    }

    @ViewBuilder private func piece(_ part: AutomationSentence.Part) -> some View {
        switch part.kind {
        case .words: Text(part.text + part.mark).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
        case .input: marked(part) { Button(part.text, action: editInput).buttonStyle(AOMWordButtonStyle()).help("Change what starts it") }
        case .scope:
            marked(part) {
                Menu { scopes } label: { Text(part.text) }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AOMWordButtonStyle())
                    .help("Where it runs")
                    .accessibilityLabel("Applies to \(part.text)")
            }
        case .step(let id): marked(part) { Button(part.text) { open(id) }.buttonStyle(AOMWordButtonStyle()).help(part.text.count > 40 ? part.text : stepHelp) }
        }
    }

    private func marked(_ part: AutomationSentence.Part, @ViewBuilder _ word: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x0_5) {
            word().truncationMode(.middle)
            if !part.mark.isEmpty { Text(part.mark).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true) }
        }
    }
}

/// 9.5.2: in a low window a long sentence leaves its place to the steps: two
/// lines of it, and the rest with one press.
struct AOMFoldedSentence<Content: View>: View {
    let isLow: Bool
    @ViewBuilder let content: Content
    @State private var full: CGFloat = 0
    @State private var isOpen = false
    @Environment(\.aomReduceMotion) private var reduceMotion

    static var twoLines: CGFloat { AOMSize.sentenceLine * 2 + AOMSpace.x2 }

    var body: some View {
        let isLong = isLow && full > Self.twoLines + AOMSpace.x2
        HStack(alignment: .bottom, spacing: AOMSpace.x2) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { full = $0 }
                .frame(maxWidth: .infinity, maxHeight: isLong && !isOpen ? Self.twoLines : nil, alignment: .topLeading)
                .clipped()
            // Its room is kept, so that showing it breaks no line anew.
            if isLow {
                AOMIconButton(isOpen ? "chevron.up" : "chevron.down", label: isOpen ? "Show Two Lines" : "Show the Whole Sentence") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { isOpen.toggle() }
                }
                .opacity(isLong ? 1 : 0)
                .disabled(!isLong)
                .accessibilityHidden(!isLong)
            }
        }
    }
}

/// A word of a sentence that can be clicked: a quiet tint, no border.
struct AOMWordButtonStyle: ButtonStyle {
    @State private var isPointed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(AOMColor.text)
            .lineLimit(1)
            .padding(.horizontal, AOMSpace.x2)
            .background(isPointed || configuration.isPressed ? AOMColor.wordWashPointed : AOMColor.wordWash,
                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isPointed = $0 }
    }
}
