import AOMCore
import SwiftUI

/// 9.16.0: a new automation in the order it is thought of: what starts it,
/// what it does, and where, read whole before it is added. Until Add nothing
/// is made, so Cancel leaves the automations as they were.
enum NewAutomationStage: Int, CaseIterable {
    case input, action, review

    var title: String {
        switch self {
        case .input: return "Input"
        case .action: return "Action"
        case .review: return "Where and Review"
        }
    }
    var next: Self? { Self(rawValue: rawValue + 1) }
    var previous: Self? { Self(rawValue: rawValue - 1) }
}

/// Which of the three this is, in words and numbers; the ones behind can be
/// pressed to go back.
struct NewAutomationStageBar: View {
    let stage: NewAutomationStage
    let go: (NewAutomationStage) -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            ForEach(NewAutomationStage.allCases, id: \.self) { item in
                if item != .input {
                    Image(systemName: "chevron.right").aomText(AOMFont.caption, AOMColor.textSecondary).accessibilityHidden(true)
                }
                let name = Text("\(item.rawValue + 1). \(item.title)")
                    .aomText(AOMFont.callout.weight(item == stage ? .semibold : .regular), item == stage ? AOMColor.text : AOMColor.textGuide)
                    .frame(minHeight: AOMIcon.hitArea)
                Group {
                    if item.rawValue < stage.rawValue {
                        Button { go(item) } label: { name.contentShape(Rectangle()) }.buttonStyle(AOMPressStyle())
                    } else { name }
                }
                .accessibilityLabel("Step \(item.rawValue + 1) of \(NewAutomationStage.allCases.count), \(item.title)")
                .accessibilityAddTraits(.aomSelected(item == stage))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x1)
    }
}

/// The first action, by name or by what it does. None is a choice too: the
/// editor adds as many as are wanted.
struct NewAutomationActionList: View {
    @Binding var chosen: ActionType?
    @State private var query = ""
    private let store = ActionPickerStore()

    private static let hidden: Set<ActionType> = [.toggleDoNotDisturb]

    /// While nothing is typed: the ones used before, then every other by kind.
    private var found: [(title: String, types: [ActionType])] {
        let all = ActionType.allCases.filter { !Self.hidden.contains($0) }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return [("Matches", ActionSearch.results(for: query, in: all))]
        }
        let known = store.favorites + store.recents.filter { !store.favorites.contains($0) }
        let groups = ActionCategory.allCases.map { ($0.rawValue, ActionType.actionsForCategory($0).filter { !Self.hidden.contains($0) }) }
        return (known.isEmpty ? [] : [("Favorites & Recent", known)]) + groups.filter { !$0.1.isEmpty }
    }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("What should it do?").aomText(AOMFont.title.weight(.semibold), AOMColor.text).accessibilityAddTraits(.isHeader)
                Text("Choose the first action. More can follow in the editor.").aomText(AOMFont.callout, AOMColor.textGuide)
            }
            TextField("Search actions", text: $query)
                .accessibilityLabel("Search actions")
                .aomSearchBox($query)
            if found.allSatisfy(\.types.isEmpty) {
                AOMEmptyState("No Matches", systemImage: "magnifyingglass", message: "")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $chosen) {
                    ForEach(found, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.types, id: \.self) { type in row(type).tag(Optional(type)) }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .aomSoftSelection()
                .accessibilityLabel("Actions")
            }
        }
        .padding(AOMSpace.x5)
        .frame(height: AOMEditorSize.actionPicker.height)
    }

    private func row(_ type: ActionType) -> some View {
        HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            AOMIconTile(type.iconName, tint: type.category.tint, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 1) {
                Text(type.rawValue).font(AOMFont.body.weight(.medium)).lineLimit(1)
                Text(type.description).aomText(AOMFont.caption, .aomGuide).lineLimit(1)
            }
        }
        .help(type.description)
        .listRowSeparator(.hidden)
        .aomRowPlate(chosen == type)
    }
}

/// What is worth knowing before it is added, each from the automations and the
/// permissions as they are now.
struct NewAutomationNote: Equatable, Identifiable {
    enum Kind: Equatable { case shared, overridden, lacks, empty }
    let kind: Kind
    let text: String
    var id: String { text }

    /// `asks`: a press of a shortcut with several automations asks which one.
    static func notes(_ draft: Trigger, among triggers: [Trigger], asks: Bool, appName: (String) -> String) -> [Self] {
        var notes: [Self] = []
        var live = draft
        live.isEnabled = true
        let peers = AutomationInputIndex(triggers.filter { $0.id != draft.id } + [live]).others(live)
        if !peers.isEmpty {
            let who = peers.count == 1 ? "“\(peers[0].displayName)” uses" : "\(peers.count) other automations use"
            var isShortcut = false
            if case .keyboardShortcut = draft.input { isShortcut = true }
            let then = isShortcut && asks ? "A press asks which one to run." : peers.count == 1 ? "Both run." : "All of them run."
            notes.append(.init(kind: .shared, text: "\(who) this input here too. \(then)"))
        }
        // One for the app in front goes before one for every app.
        let same = triggers.filter { $0.isEnabled && $0.id != draft.id && $0.input == draft.input && $0.activationGroupID == nil }
        let app = draft.appBundleID.flatMap { $0.isEmpty ? nil : $0 }
        if draft.activationGroupID == nil {
            if let app, let everywhere = same.first(where: { ($0.appBundleID ?? "").isEmpty }) {
                notes.append(.init(kind: .overridden, text: "In \(appName(app)) this runs in place of “\(everywhere.displayName)”, which is for every app."))
            } else if app == nil, let first = same.first(where: { !($0.appBundleID ?? "").isEmpty }), let id = first.appBundleID {
                notes.append(.init(kind: .overridden, text: "In \(appName(id)) “\(first.displayName)” runs in place of this one."))
            }
        }
        if draft.actions.isEmpty {
            if case .typedString = draft.input { return notes }
            notes.append(.init(kind: .empty, text: "It has no action yet, so nothing happens until you add one."))
        } else if let lacks = ActionTree.problem(draft.actions) ?? ActionTree.missing(draft.actions) {
            notes.append(.init(kind: .lacks, text: "\(lacks) The editor opens on it."))
        }
        return notes
    }
}

/// The whole of it before it is added: when, then, where, and what to know.
struct NewAutomationReview: View {
    @Binding var draft: Trigger
    let preset: Preset
    @ObservedObject private var access = AOMAccessWatch.shared

    private var scope: Binding<String> {
        Binding(get: {
            if let id = draft.activationGroupID { return "group:" + id.uuidString }
            return draft.appBundleID.flatMap { $0.isEmpty ? nil : "app:" + $0 } ?? "global"
        }, set: { value in
            if value.hasPrefix("group:"), let id = UUID(uuidString: String(value.dropFirst(6))) {
                (draft.activationGroupID, draft.appBundleID) = (id, nil)
            } else {
                (draft.activationGroupID, draft.appBundleID) = (nil, value == "global" ? nil : String(value.dropFirst(4)))
            }
        })
    }

    var body: some View {
        let notes = NewAutomationNote.notes(draft, among: preset.triggers, asks: ConflictPaletteSettings.isEnabled) { AOMAppDisplayName.name($0) }
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Read it through").aomText(AOMFont.title.weight(.semibold), AOMColor.text).accessibilityAddTraits(.isHeader)
                Text("Nothing is added until you press Add Automation.").aomText(AOMFont.callout, AOMColor.textGuide)
            }
            AOMSection {
                line("When", draft.requiredModifiers != nil ? "\(draft.modifierLabel) \(draft.input.displayName)" : draft.input.displayName)
                line("Then", draft.actions.first.map { $0.actionType.rawValue } ?? "No action yet", detail: draft.actions.first?.actionType.description)
                AOMSettingRow("Works In", detail: "One for an app goes before one for every app") {
                    AOMPopUp("Works in", selection: scope) {
                        Text("Every app").tag("global")
                        ForEach(preset.appTargets.filter { !$0.isGlobal }) { target in
                            if let id = target.bundleID { Text("Only in " + target.name).tag("app:" + id) }
                        }
                        if let id = draft.appBundleID, !id.isEmpty, !preset.appTargets.contains(where: { $0.bundleID == id }) {
                            Text("Only in " + AOMAppDisplayName.name(id)).tag("app:" + id)
                        }
                        ForEach(preset.activationGroups) { group in Text("Group: " + group.name).tag("group:" + group.id.uuidString) }
                    }
                    .labelsHidden()
                }
                AOMToggleRow("On", detail: draft.isEnabled ? "It answers its input as soon as it’s added" : "It waits until you turn it on", isOn: $draft.isEnabled)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                ForEach(notes) { note in
                    Label(note.text, systemImage: note.kind == .empty ? "info.circle" : "exclamationmark.triangle")
                        .aomText(AOMFont.callout, note.kind == .empty ? AOMColor.textGuide : AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let permission = access.blocking {
                    HStack(spacing: AOMSpace.x2) {
                        Label(permission.attentionSentence, systemImage: "lock")
                            .aomText(AOMFont.callout, AOMColor.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: AOMSpace.x2)
                        Button("Allow…") { _ = permission.openSettings() }.buttonStyle(AOMSoftButtonStyle()).fixedSize()
                    }
                }
                if notes.isEmpty, access.blocking == nil {
                    Label("No other automation uses this input here, and the permissions it needs are on.", systemImage: "checkmark.circle")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .aomVisibleTask { await AOMAccessWatch.shared.follow() }
    }

    private func line(_ title: String, _ value: String, detail: String? = nil) -> some View {
        AOMSettingRow(title, detail: detail) {
            Text(value).aomText(AOMFont.body, AOMColor.text).lineLimit(3).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
