import AOMCore
import AppKit
import Combine
import SwiftUI

/// Edits Conditional Activation Groups: which apps a group covers and, after
/// BetterTouchTool, when it is active (time, power, displays, an app's
/// window). Automations join a group from the editor's "Applies to" menu.
struct ActivationGroupsEditor: View {
    /// Changed through this; what the editor shows of it is `shown`.
    let appState: AppState
    @StateObject private var shown: WorkspaceValueProjection<[ActivationGroup]>
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var pendingDeletion: Deletion?

    /// 7.61 (line audit W15): what Delete asked about — the group, the preset
    /// it was asked in and the automations that go with it — so the delete
    /// removes those, not what the current preset holds by then.
    private struct Deletion {
        let group: ActivationGroup
        let presetID: UUID
        let automations: Set<UUID>
    }

    init(appState: AppState) {
        self.appState = appState
        _shown = StateObject(wrappedValue: WorkspaceValueProjection(appState) { preset, _ in preset.activationGroups })
    }

    private var groups: [ActivationGroup] { shown.value }

    private func deletion(of id: UUID?) -> Deletion? {
        guard let group = groups.first(where: { $0.id == id }) else { return nil }
        return Deletion(group: group, presetID: appState.currentPreset.id,
                        automations: Set(appState.currentPreset.triggers.filter { $0.activationGroupID == group.id }.map(\.id)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $selectedID) {
                        ForEach(groups) { group in
                            AOMListRow(group.name, dimmed: !group.isEnabled) {
                                Image(systemName: "square.stack.3d.up")
                            }
                            .tag(group.id)
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: false))
                    // The key a list is emptied with; the minus button was the only way (9.3.1).
                    .onDeleteCommand { pendingDeletion = deletion(of: selectedID) }
                    AOMDivider()
                    HStack(spacing: AOMSpace.x1) {
                        Button { add() } label: { Image(systemName: "plus") }.help("New Group")
                        Button { pendingDeletion = deletion(of: selectedID) } label: { Image(systemName: "minus") }
                            .disabled(selectedID == nil).help("Delete Group")
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(AOMSpace.x2)
                }
                .frame(width: AOMEditorSize.groupsList)
                AOMDivider(axis: .vertical)
                Group {
                    // Read by ID: a position could name another group, or none, once the list changed.
                    if let group = groups.first(where: { $0.id == selectedID }) {
                        ActivationGroupForm(group: Binding(
                            get: { groups.first { $0.id == group.id } ?? group },
                            set: { appState.updateActivationGroup($0) }))
                        .id(group.id)
                    } else {
                        AOMEmptyState("No Group Selected", systemImage: "square.stack.3d.up", message: "") {
                            Button("New Group") { add() }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            AOMDivider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .padding(AOMSpace.x3)
        }
        .frame(minWidth: AOMEditorSize.groupsEditorMinimum.width, idealWidth: AOMEditorSize.groupsEditorIdeal.width,
               minHeight: AOMEditorSize.groupsEditorMinimum.height, idealHeight: AOMEditorSize.groupsEditorIdeal.height)
        .onAppear { selectedID = selectedID ?? appState.selectedActivationGroupID ?? groups.first?.id }
        .confirmationDialog("Delete “\(pendingDeletion?.group.name ?? "")”?",
                            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
            Button("Delete Group and Its Automations", role: .destructive) {
                guard let asked = pendingDeletion else { return }
                pendingDeletion = nil
                guard let now = deletion(of: asked.group.id), now.presetID == asked.presetID,
                      now.automations == asked.automations else {
                    // The preset or the group's automations changed: ask about what is there now.
                    DispatchQueue.main.async { pendingDeletion = deletion(of: asked.group.id) }
                    return
                }
                appState.removeActivationGroup(asked.group.id)
                selectedID = groups.first?.id
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text(Self.deletionMessage(pendingDeletion?.automations.count ?? 0))
        }
    }

    private func add() {
        let id = appState.addActivationGroup(name: "New Group")
        selectedID = id
    }

    static func deletionMessage(_ count: Int) -> String {
        switch count {
        case 0: return "No automation applies only to this group."
        case 1: return "The automation that applies only to this group is deleted with it; it never becomes global."
        default: return "The \(count) automations that apply only to this group are deleted with it; they never become global."
        }
    }

}

/// One group's settings, as a grouped form.
private struct ActivationGroupForm: View {
    @Binding var group: ActivationGroup
    /// The name as it is typed; kept on Return and when the field is left
    /// (9.2: every letter saved the automations).
    @State private var name = ""
    @FocusState private var isNaming: Bool

    private func keepName() {
        let typed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        guard !typed.isEmpty else { name = group.name; return }
        if typed != group.name { group.name = typed }
    }

    private var conditions: Binding<ActivationConditions> {
        Binding(get: { group.conditions ?? ActivationConditions() },
                set: { group.conditions = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .focused($isNaming)
                    .onSubmit(keepName)
                    .onChange(of: isNaming) { _, naming in if !naming { keepName() } }
                Toggle("Enabled", isOn: $group.isEnabled)
            }
            Section {
                Toggle("All applications", isOn: $group.appliesToAllApps)
                if !group.appliesToAllApps {
                    AppListEditor(title: "Applications", bundleIDs: $group.includedBundleIDs)
                }
                AppListEditor(title: "Except", bundleIDs: $group.excludedBundleIDs)
                Toggle("Turn off global automations while this group is active", isOn: $group.disableGlobalTriggers)
            } header: {
                Text("Apps")
            }
            Section {
                ConditionsForm(conditions: conditions)
            } header: {
                Text("Only When")
            }
        }
        .formStyle(.grouped)
        .onAppear { name = group.name }
        .onDisappear(perform: keepName)
    }
}

private struct ConditionsForm: View {
    @Binding var conditions: ActivationConditions
    /// The apps that are open, by name. 9.2 (re-review 15-23): they were
    /// filtered and sorted again each time the form was drawn.
    @State private var apps: [RunningApp] = []

    private struct RunningApp: Identifiable {
        let id: String
        let name: String
    }

    private func readApps() {
        let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { RunningApp(id: $0, name: app.localizedName ?? $0) } }
        apps = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// With the chosen app, which may not be open now.
    private var choices: [RunningApp] {
        guard let chosen = conditions.requiresWindowOfBundleID, !chosen.isEmpty, !apps.contains(where: { $0.id == chosen })
        else { return apps }
        return apps + [RunningApp(id: chosen, name: AOMAppDisplayName.name(chosen))]
    }

    private var timeEnabled: Binding<Bool> {
        Binding(get: { conditions.timeWindow != nil },
                set: { conditions.timeWindow = $0 ? TriggerTimeWindow(weekdays: [2, 3, 4, 5, 6], startMinute: 540, endMinute: 1080) : nil })
    }

    var body: some View {
        Toggle("Days and times", isOn: timeEnabled)
        if let window = conditions.timeWindow {
            HStack(spacing: AOMSpace.x1) {
                ForEach(1...7, id: \.self) { day in
                    let on = window.weekdays.contains(day)
                    Toggle(Calendar.current.veryShortWeekdaySymbols[day - 1], isOn: Binding(
                        get: { on },
                        set: { value in
                            var next = window
                            next.weekdays = value ? Array(Set(next.weekdays + [day])).sorted() : next.weekdays.filter { $0 != day }
                            conditions.timeWindow = next
                        }))
                    .toggleStyle(.button)
                    // Two of the letters stand for two days each (9.3.1).
                    .help(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                }
            }
            HStack {
                DatePicker("From", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute)
            }
            .environment(\.locale, .aomClock)
        }
        Picker("Power", selection: Binding(get: { conditions.powerSource ?? "" },
                                          set: { conditions.powerSource = $0.isEmpty ? nil : $0 })) {
            Text("Any").tag("")
            Text("On Power Adapter").tag("ac")
            Text("On Battery").tag("battery")
        }
        Picker("Displays", selection: Binding(get: { displayChoice },
                                             set: { applyDisplayChoice($0) })) {
            Text("Any number").tag(0)
            Text("Built-in or one display").tag(1)
            Text("Two or more displays").tag(2)
        }
        Picker("While an app has a window", selection: Binding(get: { conditions.requiresWindowOfBundleID ?? "" },
                                                              set: { conditions.requiresWindowOfBundleID = $0.isEmpty ? nil : $0 })) {
            Text("No requirement").tag("")
            ForEach(choices) { app in Text(app.name).tag(app.id) }
        }
        .onAppear(perform: readApps)
        .onReceive(Self.appsChange.receive(on: DispatchQueue.main)) { _ in readApps() }
    }

    /// An app started or quit.
    private static let appsChange = NSWorkspace.shared.notificationCenter
        .publisher(for: NSWorkspace.didLaunchApplicationNotification)
        .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))

    private var displayChoice: Int {
        switch (conditions.minimumDisplayCount, conditions.maximumDisplayCount) {
        case (nil, 1?): return 1
        case (2?, nil): return 2
        default: return 0
        }
    }

    private func applyDisplayChoice(_ choice: Int) {
        conditions.minimumDisplayCount = choice == 2 ? 2 : nil
        conditions.maximumDisplayCount = choice == 1 ? 1 : nil
    }

    private func minuteBinding(_ key: WritableKeyPath<TriggerTimeWindow, Int>) -> Binding<Date> {
        Binding(get: {
            let minute = conditions.timeWindow?[keyPath: key] ?? 0
            return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            guard var window = conditions.timeWindow else { return }
            window[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            conditions.timeWindow = window
        })
    }
}

/// A list of apps by bundle ID with add (Applications folder) and remove.
private struct AppListEditor: View {
    let title: String
    @Binding var bundleIDs: [String]

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: AOMSpace.x1) {
                ForEach(bundleIDs, id: \.self) { bundleID in
                    HStack(spacing: AOMSpace.x2) {
                        if let icon = AppMetadataCache.shared.icon(for: bundleID) {
                            Image(nsImage: icon).resizable().frame(width: AOMIcon.row, height: AOMIcon.row)
                        }
                        let name = AOMAppDisplayName.name(bundleID)
                        Text(name).lineLimit(1)
                        Button { bundleIDs.removeAll { $0 == bundleID } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Remove \(name)")
                    }
                }
                AOMAddAppButton(excluded: Set(bundleIDs)) { bundleIDs = AOMAppsField.adding($0, to: bundleIDs) }
            }
        }
    }

}
