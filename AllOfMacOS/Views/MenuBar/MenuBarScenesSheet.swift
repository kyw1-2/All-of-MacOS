import AOMCore
import AppKit
import SwiftUI

/// 8.15 (feature spec E18): "Switch Presets Automatically". Each row pairs a
/// situation with a saved preset; the first row that matches is applied
/// (Bartender's triggers, One Switch's and SwitchBar's context rules).
struct MenuBarScenesSheet: View {
    let presets: [MenuBarPresets.Preset]
    @ObservedObject private var monitor = MenuBarSceneMonitor.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [MenuBarScene] = []
    @State private var loaded = false
    @State private var failure: AOMFailureNotice.Failure?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("arrow.triangle.2.circlepath")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Switch Presets Automatically")
                        .aomText(AOMFont.title, AOMColor.text)
                    Text("The first rule that matches applies its preset. When none matches, the default layout returns.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if presets.isEmpty {
                        AOMNotice(info: "Save a preset first",
                                  detail: "Arrange the menu bar, then choose Presets › Save Current Layout as Preset…")
                    }
                    // 9.3.1: rules were saved and did nothing, and nothing said so.
                    if !modules.isOn(.menuBarHider) {
                        AOMNotice(.info, "Hiding is off", detail: "Rules are kept, and apply once it is on.") {
                            Button("Turn On Hiding") { modules.set(.menuBarHider, on: true) }.controlSize(.small)
                        }
                    }
                    AOMSection("Rules", footer: "Rules are checked from the top. Nothing about your network or location is read.") {
                        if draft.isEmpty {
                            Text("No rules yet")
                                .aomText(AOMFont.body, AOMColor.textGuide)
                                .padding(.horizontal, AOMSpace.rowInset)
                                .padding(.vertical, AOMSpace.x2)
                        }
                        AOMReorderStack(items: draft, name: \.presetName, move: { draft = AOMReorderPlan.moved(draft, from: $0, to: $1) }) { scene, _, handle in
                            row(Binding(get: { draft.first { $0.id == scene.id } ?? scene }, set: { value in
                                if let index = draft.firstIndex(where: { $0.id == scene.id }) { draft[index] = value }
                            }), handle)
                        }
                    }
                    Menu {
                        Button("On Battery") { add(.onBattery) }
                        Button("On Power Adapter") { add(.onPowerAdapter) }
                        Button("Low Battery") { add(.batteryAtMost(20)) }
                        Button("External Display Connected") { add(.externalDisplay) }
                        Menu("App in Front") { RunningAppItems { add(.app(bundleID: $0.bundleID, name: $0.name)) } }
                        Button("Work Hours") { add(.schedule(days: [2, 3, 4, 5, 6], start: 9 * 60, end: 18 * 60)) }
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                    .fixedSize()
                    .disabled(presets.isEmpty)
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            if let failure {
                AOMFailureNotice(failure: failure, again: save)
                    .padding(.horizontal, AOMSpace.x5)
                    .padding(.top, AOMSpace.x3)
            }
            HStack(spacing: AOMSpace.x2) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                .keyboardShortcut(.defaultAction)
                .aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x5)
            .padding(.vertical, AOMSpace.x3)
        }
        .frame(width: 600, height: 520)
        .background(AOMColor.canvas)
        .onAppear {
            guard !loaded else { return }
            draft = monitor.scenes
            loaded = true
        }
    }

    private func save() {
        if monitor.setScenes(draft) { dismiss() } else {
            failure = .init(title: "Couldn’t save the rules", detail: "The saved rules couldn’t be read, so they were left as they are. Your changes are still here.")
        }
    }

    private func row(_ scene: Binding<MenuBarScene>, _ handle: AOMReorderHandle) -> some View {
        let current = scene.wrappedValue
        return HStack(spacing: AOMSpace.x2) {
            handle
            Toggle("On", isOn: scene.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(current.isEnabled ? "Turn this rule off" : "Turn this rule on")
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                triggerEditor(scene)
                if monitor.activeSceneID == current.id {
                    Text("Applied now").aomText(AOMFont.caption, AOMColor.textGuide)
                }
            }
            Spacer(minLength: AOMSpace.x2)
            Image(systemName: "arrow.right")
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .accessibilityHidden(true)
            AOMPopUp("Preset", selection: scene.presetName, fills: true) {
                ForEach(presets) { Text($0.name).tag($0.name) }
                if !presets.contains(where: { $0.name == current.presetName }) {
                    Text("\(current.presetName) (deleted)").tag(current.presetName)
                }
            }
            .labelsHidden()
            .frame(width: 150)
            AOMIconButton("minus.circle", label: "Remove Rule") {
                draft.removeAll { $0.id == current.id }
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .aomActionMenu(ring: AOMRadius.well) { handle.actions(remove: "Remove Rule") { draft.removeAll { $0.id == current.id } } }
    }

    @ViewBuilder
    private func triggerEditor(_ scene: Binding<MenuBarScene>) -> some View {
        switch scene.wrappedValue.trigger {
        case .batteryAtMost(let percent):
            Stepper(value: Binding(get: { percent }, set: { scene.wrappedValue.trigger = .batteryAtMost($0) }),
                    in: 5...95, step: 5) {
                Text(MenuBarSceneEngine.describe(.batteryAtMost(percent))).aomText(AOMFont.body, AOMColor.text)
            }
        case .schedule(let days, let start, let end):
            HStack(spacing: AOMSpace.x1) {
                AOMPopUp("Days", selection: Binding(get: { Self.dayChoice(days) },
                                                  set: { scene.wrappedValue.trigger = .schedule(days: $0.days, start: start, end: end) })) {
                    ForEach(DayChoice.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                DatePicker("From", selection: Self.time(start) { scene.wrappedValue.trigger = .schedule(days: days, start: $0, end: end) },
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.locale, .aomClock)
                Text("to").aomText(AOMFont.body, AOMColor.textGuide)
                DatePicker("To", selection: Self.time(end) { scene.wrappedValue.trigger = .schedule(days: days, start: start, end: $0) },
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.locale, .aomClock)
            }
        default:
            Text(MenuBarSceneEngine.describe(scene.wrappedValue.trigger))
                .aomText(AOMFont.body, AOMColor.text)
        }
    }

    private func add(_ trigger: MenuBarScene.Trigger) {
        let preset = presets.first(where: { $0.name != MenuBarPresets.applied })?.name ?? presets.first?.name ?? ""
        draft.append(MenuBarScene(presetName: preset, trigger: trigger))
    }

    enum DayChoice: String, CaseIterable, Identifiable {
        case everyDay, weekdays, weekends
        var id: String { rawValue }
        var title: String {
            switch self {
            case .everyDay: return "Every Day"
            case .weekdays: return "Weekdays"
            case .weekends: return "Weekends"
            }
        }
        var days: [Int] {
            switch self {
            case .everyDay: return []
            case .weekdays: return [2, 3, 4, 5, 6]
            case .weekends: return [1, 7]
            }
        }
    }

    static func dayChoice(_ days: [Int]) -> DayChoice {
        DayChoice.allCases.first { Set($0.days) == Set(days) } ?? .everyDay
    }

    /// A minute-of-day binding through a Date for the time pickers.
    static func time(_ minute: Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        })
    }

    /// A view of its own, so the apps are listed with the menu that shows
    /// them, not each time a rule is edited (9.2, re-review 05-30).
    private struct RunningAppItems: View {
        let add: (RunningApp) -> Void
        var body: some View {
            ForEach(MenuBarScenesSheet.runningApps) { app in Button(app.name) { add(app) } }
        }
    }

    struct RunningApp: Identifiable, Hashable {
        let bundleID: String
        let name: String
        var id: String { bundleID }
    }

    /// Regular apps now running, by name: the ones a rule is likely about.
    static var runningApps: [RunningApp] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningApp? in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return RunningApp(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
