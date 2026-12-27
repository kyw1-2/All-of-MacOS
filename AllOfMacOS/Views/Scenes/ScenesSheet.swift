import AOMCore
import AppKit
import SwiftUI

/// 7.3: Window Tiling › Scenes — the scenes, each with its plan (what will
/// happen, what is already so, what can't run on this Mac now), Run, Run
/// Failed Steps and the last run's results; New and Edit open the editor.
struct ScenesSheet: View {
    @ObservedObject private var store = SceneStore.shared
    @ObservedObject private var runner = SceneRunner.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()
    @State private var editing: SceneProfile?
    @State private var previewing: UUID?
    /// The previewed scene's plan. 9.2 (re-review 09-21): made for Preview, after
    /// a run and after an edit. Each step of a run and each redraw asked macOS
    /// for the open apps and the sound outputs again.
    @State private var plan: [SceneStepResult] = []

    private func readPlan() {
        plan = store.scenes.first { $0.id == previewing }.map { ScenePlanner.preview($0, state: .live()) } ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            SnapSheetHeader(title: "Scenes") { dismiss() }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                AOMEditorNote("A scene opens your apps, waits for their windows, arranges them with a saved layout, then sets the sound output, appearance and Keep Awake, and quits the apps you name — in that order. Each step says what it did; nothing that is already so is done twice.")
                if let problem = store.problem {
                    AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                    }
                }
                if store.scenes.isEmpty {
                    AOMInlineEmpty(symbol: "theatermasks", message: "No scenes yet. A scene is one click for “Coding”, “Meeting” or “Writing”.")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        ForEach(store.scenes) { scene in sceneCard(scene) }
                    }
                }
                .frame(minHeight: 200, maxHeight: 420)
                HStack {
                    if runner.isRunning, let step = runner.current {
                        ProgressView().controlSize(.small)
                        Text(step.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        Button("Cancel") { runner.cancel() }
                    }
                    Spacer()
                    // 9.4: a scene made of what is open now.
                    Button("Save What’s Open…") { AOMFileToolsLauncher.saveWhatsOpen() }
                    Button("New Scene…") { editing = SceneProfile(name: "") }
                }
            }
            .padding(AOMSpace.x4)
        }
        .frame(width: AOMSize.readableText)
        .aomToast(toast)
        .onChange(of: store.scenes) { _, _ in readPlan() }
        .onChange(of: runner.isRunning) { _, running in if !running { readPlan() } }
        .aomSheet(item: $editing) { scene in
            SceneEditor(scene: scene) { saved in
                if let problem = store.save(saved) { return problem }
                editing = nil
                return nil
            } onCancel: { editing = nil }
        }
    }

    /// 9.3.1: with an Undo, as the clipboard's runbooks and menus have (U5);
    /// a scene of ten steps was gone at one press.
    private func delete(_ scene: SceneProfile) {
        let index = SceneStore.shared.scenes.firstIndex { $0.id == scene.id } ?? .max
        AOMDelete.now("Delete Scene", said: "Deleted “\(scene.name)”", undoManager: undoManager, toast: toast,
                      perform: { SceneStore.shared.delete(scene.id) }, revert: { SceneStore.shared.restore(scene, at: index) })
    }

    private func sceneCard(_ scene: SceneProfile) -> some View {
        let results = runner.results[scene.id]
        let failed = Set(results?.filter(\.isFailure).map(\.id) ?? [])
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "theatermasks").foregroundStyle(AOMModule.tiling.hue).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.name).font(AOMFont.headline)
                    Text(ScenePlanner.steps(scene).map(\.title).joined(separator: " → "))
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(2)
                }
                Spacer(minLength: AOMSpace.x2)
                Button(previewing == scene.id ? "Hide Plan" : "Preview") {
                    previewing = previewing == scene.id ? nil : scene.id
                    readPlan()
                }
                if !failed.isEmpty {
                    Button("Run Failed Steps") { runner.run(scene, only: failed) }.disabled(runner.isRunning)
                }
                Button("Run") { runner.run(scene) }.disabled(runner.isRunning)
                AOMIconMenu(label: "More for \(scene.name)") {
                    Button("Edit…") { editing = scene }
                    Button("Delete", role: .destructive) { delete(scene) }
                }
            }
            if previewing == scene.id {
                stepList(plan, preview: true)
            } else if let results {
                stepList(results, preview: false)
            }
        }
        .padding(AOMSpace.x3)
        .aomContentCard(radius: AOMRadius.card, padding: 0)
    }

    private func stepList(_ steps: [SceneStepResult], preview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(preview ? "Plan for now" : "Last run").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            ForEach(steps) { result in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol(result.outcome, preview: preview))
                        .foregroundStyle(tint(result.outcome))
                        .accessibilityHidden(true)
                    Text(preview ? previewLine(result) : result.line)
                        .aomText(AOMFont.caption, AOMColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func previewLine(_ result: SceneStepResult) -> String {
        switch result.outcome {
        case .already: return "\(result.step.title) — already so, skipped"
        case .skipped(let why): return "\(result.step.title) — can't run now: \(why)"
        default: return "\(result.step.stage): \(result.step.title)"
        }
    }

    private func symbol(_ outcome: SceneStepResult.Outcome, preview: Bool) -> String {
        switch outcome {
        case .done: return preview ? "circle" : "checkmark.circle.fill"
        case .already: return "equal.circle"
        case .skipped: return "minus.circle"
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "stop.circle"
        }
    }

    private func tint(_ outcome: SceneStepResult.Outcome) -> Color {
        switch outcome {
        case .done: return AOMColor.successText
        case .already: return AOMColor.textSecondary
        case .skipped, .cancelled: return AOMColor.warningText
        case .failed: return AOMColor.dangerText
        }
    }
}

/// The scene editor: each stage in running order, the problems that stop
/// Save (an app set to open and to quit, no name, no step).
struct SceneEditor: View {
    @State var scene: SceneProfile
    /// What kept it from being saved; nil when it is.
    let onSave: (SceneProfile) -> String?
    let onCancel: () -> Void
    /// 9.5.9: what is to run it by itself, added once the scene is saved. It
    /// was added at once, and ran the scene after Cancel too.
    @State private var newTriggers: [SystemTriggerKind] = []
    @ObservedObject private var windows = WindowManager.shared
    /// Read once when the editor opens, not on every keystroke (7.3 review).
    @State private var outputs: [AudioOutputDevice] = []
    /// 9.2: the open apps too, and when one opens or quits.
    @State private var openApps: [SceneApp] = []
    @FocusState private var nameFocused: Bool
    /// As it was when the editor opened, and what Done found missing.
    @State private var opened: SceneProfile?
    @State private var missing: String?
    @State private var refusal: String?

    private static let keepAwakeChoices: [(String, Int?)] = [("Leave as it is", nil), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240), ("Until turned off", 0)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SnapSheetHeader(title: scene.name.isEmpty ? "New Scene" : scene.name) { done() }
            if let missing, scene.problems.contains(missing) {
                AOMEditorNote(missing, tone: .warning)
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.top, AOMSpace.x2)
            }
            if let refusal {
                AOMEditorNote("Not saved: \(refusal)", tone: .warning)
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.top, AOMSpace.x2)
            }
            Form {
                TextField("Name", text: $scene.name, prompt: Text("Coding, Meeting, Writing…"))
                    .focused($nameFocused)
                Section("1 · Open apps") {
                    appList($scene.launchApps, waits: true)
                }
                // 9.4: what Save What's Open kept; new things come from there.
                if let contents = scene.contents { SceneContentsSection(contents: contents) { scene.contents = $0.isEmpty ? nil : $0 } }
                Section("2 · Arrange windows") {
                    Picker("Saved layout", selection: $scene.layoutName) {
                        Text("Leave windows as they are").tag(String?.none)
                        ForEach(windows.layouts) { Text($0.name).tag(Optional($0.name)) }
                    }
                    if windows.layouts.isEmpty {
                        AOMEditorNote("Save a layout first in Window Tiling › Saved Windows.")
                    }
                }
                Section("3 · Sound, appearance, Keep Awake") {
                    HStack {
                        Text("Sound output")
                        Spacer()
                        Text(scene.audio?.name ?? "Leave as it is").foregroundStyle(AOMColor.textGuide)
                        Menu("Choose") {
                            Button("Leave as it is") { scene.audio = nil }
                            Divider()
                            ForEach(outputs) { device in
                                Button(device.name) {
                                    scene.audio = SceneAudioTarget(uid: device.uid, name: device.name, transport: SceneAudio.transport(of: device.id))
                                }
                            }
                        }
                        .fixedSize()
                    }
                    Picker("Appearance", selection: $scene.appearance) {
                        Text("Leave as it is").tag(SceneAppearance?.none)
                        ForEach(SceneAppearance.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    AOMPicker("Keep Awake", selection: $scene.keepAwakeMinutes, Self.keepAwakeChoices, id: \.0) { Text($0.0).tag($0.1) }
                }
                Section("4 · Quit apps (last)") {
                    appList($scene.quitApps, waits: false)
                    AOMEditorNote("Apps are asked to quit like ⌘Q: one with unsaved work asks you first.")
                }
                // 7.22 (DeepSeek 7.21 report §4.6): the scene runs by itself.
                Section("5 · Run by itself") {
                    let triggers = SceneAutomation.triggers(for: scene, in: AppState.current?.currentPreset.triggers ?? [])
                    let taken = SceneAutomation.kinds(of: triggers) + newTriggers
                    ForEach(triggers) { trigger in
                        Label(trigger.input.displayName, systemImage: "bolt").foregroundStyle(trigger.isEnabled ? AOMColor.text : AOMColor.textGuide)
                    }
                    ForEach(newTriggers, id: \.self) { kind in
                        HStack {
                            Label(TriggerInput.systemEvent(kind).displayName, systemImage: "bolt")
                            Spacer()
                            Text("Added on Save").aomText(AOMFont.callout, AOMColor.textGuide)
                            Button { newTriggers.removeAll { $0 == kind } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove \(TriggerInput.systemEvent(kind).displayName)")
                        }
                    }
                    Menu("Add a Trigger") {
                        ForEach(SceneAutomation.choices, id: \.title) { choice in
                            Button(choice.title) { newTriggers.append(choice.kind) }.disabled(taken.contains(choice.kind))
                        }
                    }
                    .fixedSize()
                    AOMEditorNote("Save adds an automation that runs this scene; change or remove it in Automation › Other Triggers.")
                }
                if !scene.problems.isEmpty {
                    Section {
                        ForEach(scene.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(AOMColor.warningText)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onCancel() }
                AOMSaveButton(missing: scene.problems.map { problem in
                    .init(message: problem) { if scene.name.aomIsBlank { nameFocused = true } }
                }) { save() }
            }
            .padding(AOMSpace.x3)
        }
        .frame(width: 520, height: 640)
        .onAppear {
            if opened == nil { opened = scene }
            AudioOutputService.invalidateDeviceCache()
            outputs = AudioOutputService.devices()
            readOpenApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in readOpenApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in readOpenApps() }
    }

    /// 9.3.1: Done, the filled button that Return presses, threw the changes
    /// away as Cancel does. It saves them; with nothing changed it closes, and
    /// with something missing it says what, as Save does.
    private func done() {
        if scene == opened, newTriggers.isEmpty { return onCancel() }
        guard let problem = scene.problems.first else { return save() }
        missing = problem
        if scene.name.aomIsBlank { nameFocused = true }
    }

    private func save() {
        refusal = onSave(scene)
        guard refusal == nil else { return }
        // Where the scene is by now, and only what it doesn't have yet.
        guard SceneStore.shared.scenes.contains(where: { $0.id == scene.id }) else { return }
        SceneAutomation.add(newTriggers, for: scene)
        newTriggers = []
    }

    private func readOpenApps() {
        var seen = Set([Bundle.main.bundleIdentifier ?? ""])
        openApps = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return SceneApp(bundleID: id, name: app.localizedName ?? id)
        }.sorted { $0.name < $1.name }
    }

    private func appList(_ apps: Binding<[SceneApp]>, waits: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(apps.wrappedValue) { app in
                HStack {
                    if let icon = AOMIconCache.app(app.bundleID) {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(app.name)
                    Spacer()
                    if waits {
                        Toggle("Wait for its window", isOn: Binding(get: { app.waitsForWindow }, set: { on in
                            if let index = apps.wrappedValue.firstIndex(of: app) { apps.wrappedValue[index].waitsForWindow = on }
                        }))
                        .toggleStyle(.checkbox)
                        .help("Off for apps that have no windows (menu bar apps)")
                    }
                    Button { apps.wrappedValue.removeAll { $0.bundleID == app.bundleID } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(app.name)")
                }
            }
            Menu("Add App") {
                let taken = Set(apps.wrappedValue.map(\.bundleID))
                ForEach(openApps.filter { !taken.contains($0.bundleID) }) { app in
                    Button(app.name) { apps.wrappedValue.append(app) }
                }
                Divider()
                Button("Choose App…") {
                    let panel = AOMFilePicker.open(types: [.application], directory: URL(fileURLWithPath: "/Applications"))
                    guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                          !apps.wrappedValue.map(\.bundleID).contains(id) else { return }
                    apps.wrappedValue.append(SceneApp(bundleID: id, name: FileManager.default.displayName(atPath: url.path)
                        .replacingOccurrences(of: ".app", with: "")))
                }
            }
            .fixedSize()
        }
    }
}


/// 7.22: automations that run a scene (Run Scene action), made from the
/// scene editor.
@MainActor
enum SceneAutomation {
    struct Choice { let title: String; let kind: SystemTriggerKind }
    static let choices: [Choice] = [
        Choice(title: "When the microphone turns on", kind: .microphoneInUse(active: true)),
        Choice(title: "When the microphone turns off", kind: .microphoneInUse(active: false)),
        Choice(title: "When a camera turns on", kind: .cameraInUse(active: true)),
        Choice(title: "When the camera turns off", kind: .cameraInUse(active: false)),
        Choice(title: "When a display connects or disconnects", kind: .displayChanged),
        Choice(title: "When Wi-Fi connects", kind: .wifiConnected(ssid: "")),
        Choice(title: "When power is connected", kind: .powerSourceChanged(ac: true)),
        Choice(title: "When the Mac wakes", kind: .systemDidWake),
    ]

    static func triggers(for scene: SceneProfile, in triggers: [Trigger]) -> [Trigger] {
        triggers.filter { trigger in
            guard case .systemEvent = trigger.input else { return false }
            return trigger.actions.contains { $0.actionType == .runScene && $0.parameters.sceneID == scene.id.uuidString }
        }
    }

    static func kinds(of triggers: [Trigger]) -> [SystemTriggerKind] {
        triggers.compactMap { if case .systemEvent(let kind) = $0.input { kind } else { nil } }
    }

    /// Pure: the automations for `kinds` the scene hasn't got, one of each.
    static func made(_ kinds: [SystemTriggerKind], for scene: SceneProfile, beside triggers: [Trigger]) -> [Trigger] {
        var taken = Set(Self.kinds(of: Self.triggers(for: scene, in: triggers)))
        return kinds.filter { taken.insert($0).inserted }.map { kind in
            var parameters = ActionParameters()
            parameters.sceneID = scene.id.uuidString
            parameters.sceneName = scene.name
            var trigger = Trigger(name: "Scene: \(scene.name)", input: .systemEvent(kind))
            trigger.actions = [TriggerAction(actionType: .runScene, parameters: parameters)]
            return trigger
        }
    }

    static func add(_ kinds: [SystemTriggerKind], for scene: SceneProfile) {
        guard let state = AppState.current else { return }
        made(kinds, for: scene, beside: state.currentPreset.triggers).forEach(state.addTrigger)
    }
}

/// 9.4 (Save What's Open): what a scene opens besides its apps, each with a
/// button that takes it out.
struct SceneContentsSection: View {
    let contents: SceneContents
    let change: (SceneContents) -> Void

    private struct Line: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        let remove: (inout SceneContents) -> Void
    }

    var body: some View {
        Section("What was open") {
            ForEach(lines) { line in
                HStack {
                    Image(systemName: line.symbol).foregroundStyle(AOMColor.textSecondary).frame(width: 18).accessibilityHidden(true)
                    Text(line.title).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(line.detail).foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                    Button {
                        var contents = contents
                        line.remove(&contents)
                        change(contents)
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(line.title)")
                }
            }
        }
    }

    private var lines: [Line] {
        var lines: [Line] = []
        for (b, browser) in contents.browsers.enumerated() {
            for (t, tab) in browser.tabs.enumerated() {
                lines.append(Line(id: "page.\(b).\(t)", symbol: "globe", title: tab.title, detail: browser.name) { contents in
                    contents.browsers[b].tabs.remove(at: t)
                    if contents.browsers[b].tabs.isEmpty { contents.browsers.remove(at: b) }
                })
            }
        }
        for (index, path) in contents.folders.enumerated() {
            lines.append(Line(id: "folder.\(index)", symbol: "folder", title: (path as NSString).lastPathComponent, detail: "Finder") { $0.folders.remove(at: index) })
        }
        func paths(_ list: [SceneContents.Paths], _ symbol: String, _ part: WritableKeyPath<SceneContents, [SceneContents.Paths]>) {
            for (a, app) in list.enumerated() {
                for (p, path) in app.paths.enumerated() {
                    lines.append(Line(id: "\(symbol).\(a).\(p)", symbol: symbol, title: (path as NSString).lastPathComponent, detail: app.name) { contents in
                        contents[keyPath: part][a].paths.remove(at: p)
                        if contents[keyPath: part][a].paths.isEmpty { contents[keyPath: part].remove(at: a) }
                    })
                }
            }
        }
        paths(contents.documents, "doc", \.documents)
        paths(contents.terminals, "terminal", \.terminals)
        if !contents.windows.isEmpty {
            lines.append(Line(id: "windows", symbol: "macwindow.on.rectangle", title: "Window places", detail: "\(contents.windows.count)") { $0.windows = [] })
        }
        return lines
    }
}
