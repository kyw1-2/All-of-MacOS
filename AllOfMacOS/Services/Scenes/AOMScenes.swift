import AOMCore
import AppKit
import Combine
import CoreAudio
import Foundation

// AOM 7.3: work scenes (DeepSeek design v2 §6.3, Codex 7.2.3 report p. 7;
// Bunch's launch/quit/audio/dark mode/dnd lines, its
// +[BunchAudio setAudioDeviceForType:to:]).
//
// A scene sets up the Mac for one kind of work in one step, in this order:
// open its apps together and wait (8 s at most, for all of them) for the first
// window of those that have one → put the windows where a saved Window Tiling layout says, after
// that finishes → the sound output, the appearance, Keep Awake → last,
// ask the apps to quit that the scene closes (their own
// Save dialogs are left to answer). Each step reports done, already so,
// skipped or failed and why; a missing device or display changes nothing;
// Cancel stops before the next step; Run Failed Steps runs only those.

struct SceneApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    /// Wait for its first window before the layout (off for apps without windows).
    var waitsForWindow = true
    var id: String { bundleID }
}

/// The output kept by its CoreAudio UID, with its name and kind to find it
/// again when the UID changes (a re-paired Bluetooth device).
struct SceneAudioTarget: Codable, Hashable {
    var uid: String
    var name: String
    var transport: UInt32 = 0
}

enum SceneAppearance: String, Codable, CaseIterable, Identifiable {
    case light, dark
    var title: String { self == .dark ? "Dark" : "Light" }
}

struct SceneProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var launchApps: [SceneApp] = []
    /// A layout saved in Window Tiling.
    var layoutName: String?
    var audio: SceneAudioTarget?
    var appearance: SceneAppearance?
    /// Keep Awake for this many minutes; 0 until turned off; nil leaves it.
    var keepAwakeMinutes: Int?
    var quitApps: [SceneApp] = []
    /// 9.4 (Save What's Open): pages, folders, files and window places.
    var contents: SceneContents?

    /// Pure: what to fix before it can be saved.
    var problems: [String] {
        var list: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { list.append("Give the scene a name") }
        let both = Set(launchApps.map(\.bundleID)).intersection(quitApps.map(\.bundleID))
        for id in both.sorted() {
            let name = launchApps.first { $0.bundleID == id }?.name ?? id
            list.append("\(name) is set to open and to quit")
        }
        if launchApps.isEmpty, layoutName == nil, audio == nil, appearance == nil, keepAwakeMinutes == nil, quitApps.isEmpty,
           contents?.isEmpty ?? true {
            list.append("Add at least one step")
        }
        return list
    }
}

/// One step of a scene, in running order.
enum SceneStep: Hashable, Identifiable {
    case launch(SceneApp)
    // 9.4: what was open in them, side by side; then every window's place.
    case pages(SceneContents.Browser)
    case folders([String])
    case files(SceneContents.Paths)
    case terminals(SceneContents.Paths)
    case windows([SavedWindowPlacement])
    case layout(String)
    case audio(SceneAudioTarget)
    case appearance(SceneAppearance)
    case keepAwake(Int)
    case quit(SceneApp)

    var id: String {
        switch self {
        case .launch(let app): return "launch.\(app.bundleID)"
        case .pages(let browser): return "pages.\(browser.bundleID)"
        case .folders: return "folders"
        case .files(let files): return "files.\(files.bundleID)"
        case .terminals(let folders): return "terminals.\(folders.bundleID)"
        case .windows: return "windows"
        case .layout(let name): return "layout.\(name)"
        case .audio(let target): return "audio.\(target.uid)"
        case .appearance(let mode): return "appearance.\(mode.rawValue)"
        case .keepAwake(let minutes): return "keepAwake.\(minutes)"
        case .quit(let app): return "quit.\(app.bundleID)"
        }
    }

    var title: String {
        switch self {
        case .launch(let app): return "Open \(app.name)"
        case .pages(let browser): return "Open \(browser.name) with \(browser.tabs.count) tab\(browser.tabs.count == 1 ? "" : "s")"
        case .folders(let paths): return "Open \(paths.count) folder\(paths.count == 1 ? "" : "s") in Finder"
        case .files(let files): return "Open \(files.name) with \(files.paths.count) document\(files.paths.count == 1 ? "" : "s")"
        case .terminals(let folders): return "Open \(folders.name) in \(folders.paths.count) folder\(folders.paths.count == 1 ? "" : "s")"
        case .windows(let windows): return "Put \(windows.count) window\(windows.count == 1 ? "" : "s") back in place"
        case .layout(let name): return "Arrange windows: \(name)"
        case .audio(let target): return "Sound output: \(target.name)"
        case .appearance(let mode): return "Appearance: \(mode.title)"
        case .keepAwake(let minutes): return minutes == 0 ? "Keep Awake until turned off" : "Keep Awake for \(minutes) min"
        case .quit(let app): return "Quit \(app.name)"
        }
    }

    /// Pure: apps are opened together, and asked to quit together.
    func runs(with other: SceneStep) -> Bool {
        switch (self, other) {
        case (.launch, .launch), (.quit, .quit): return true
        default: return stage == "Contents" && other.stage == "Contents"
        }
    }

    var stage: String {
        switch self {
        case .launch: return "Apps"
        case .pages, .folders, .files, .terminals: return "Contents"
        case .windows, .layout: return "Windows"
        case .audio, .appearance, .keepAwake: return "System"
        case .quit: return "Quit"
        }
    }
}

struct SceneStepResult: Equatable, Identifiable {
    enum Outcome: Equatable {
        case done(String?)
        case already
        case skipped(String)
        case failed(String)
        case cancelled
    }
    var step: SceneStep
    var outcome: Outcome
    var id: String { step.id }

    var isFailure: Bool { if case .failed = outcome { return true }; return false }

    var line: String {
        switch outcome {
        case .done(let note): return note.map { "\(step.title) — \($0)" } ?? step.title
        case .already: return "\(step.title) — already so"
        case .skipped(let why): return "\(step.title) — skipped: \(why)"
        case .failed(let why): return "\(step.title) — failed: \(why)"
        case .cancelled: return "\(step.title) — not run (cancelled)"
        }
    }
}

/// What the Mac looks like now, for the preview (a seam for tests).
struct SceneState {
    var runningBundleIDs: Set<String>
    var layoutNames: Set<String>
    var outputs: [(uid: String, name: String, transport: UInt32)]
    var currentOutputUID: String?
    var isDark: Bool
    var keepAwakeActive: Bool

    /// None of them there any more: nothing to open.
    func exists(_ paths: [String]) -> SceneStepResult.Outcome {
        let there = paths.filter { FileManager.default.fileExists(atPath: $0) }.count
        return there == 0 ? .skipped(paths.count == 1 ? "it isn't there any more" : "none of them is there any more") : .done(nil)
    }

    @MainActor static func live() -> SceneState {
        SceneState(runningBundleIDs: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
                   layoutNames: Set(WindowManager.shared.layouts.map(\.name)),
                   outputs: AudioOutputService.devices().map { ($0.uid, $0.name, SceneAudio.transport(of: $0.id)) },
                   currentOutputUID: AudioOutputRestore.defaultOutputUID(),
                   isDark: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark",
                   keepAwakeActive: KeepAwakeService.shared.isActive)
    }
}

enum SceneAudio {
    static func transport(of id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type) == noErr ? type : 0
    }

    /// Pure: the output for `target` — by UID, else the one output of its
    /// kind with its name, else the one with its name. Two candidates that
    /// can't be told apart: none (the scene asks instead of guessing).
    static func resolve(_ target: SceneAudioTarget, in outputs: [(uid: String, name: String, transport: UInt32)]) -> (uid: String, ambiguous: Bool)? {
        if let exact = outputs.first(where: { $0.uid == target.uid }) { return (exact.uid, false) }
        let sameKind = outputs.filter { $0.transport == target.transport && target.transport != 0 && $0.name == target.name }
        if sameKind.count == 1 { return (sameKind[0].uid, false) }
        let sameName = outputs.filter { $0.name == target.name }
        if sameName.count == 1 { return (sameName[0].uid, false) }
        if sameName.count > 1 || sameKind.count > 1 { return ("", true) }
        return nil
    }
}

enum ScenePlanner {
    /// Pure: the steps in running order.
    static func steps(_ scene: SceneProfile) -> [SceneStep] {
        // An app that comes with pages or files is opened with them.
        let filled = scene.contents?.opensApps ?? []
        var steps: [SceneStep] = scene.launchApps.filter { !filled.contains($0.bundleID) }.map { .launch($0) }
        if let contents = scene.contents {
            steps += contents.browsers.map { .pages($0) }
            if !contents.folders.isEmpty { steps.append(.folders(contents.folders)) }
            steps += contents.documents.map { .files($0) }
            steps += contents.terminals.map { .terminals($0) }
            if !contents.windows.isEmpty { steps.append(.windows(contents.windows)) }
        }
        if let layout = scene.layoutName { steps.append(.layout(layout)) }
        if let audio = scene.audio { steps.append(.audio(audio)) }
        if let appearance = scene.appearance { steps.append(.appearance(appearance)) }
        if let minutes = scene.keepAwakeMinutes { steps.append(.keepAwake(minutes)) }
        steps += scene.quitApps.map { .quit($0) }
        return steps
    }

    /// Pure: the steps in running order, those that run at the same time in
    /// one group. 9.2: an app with no window cost eight seconds, and the next
    /// one was opened after that.
    static func groups(_ steps: [SceneStep]) -> [[SceneStep]] {
        steps.reduce(into: []) { groups, step in
            if let last = groups.last?.last, step.runs(with: last) { groups[groups.count - 1].append(step) } else { groups.append([step]) }
        }
    }

    /// Pure (Codex recommended feature 6, the preview): each step and
    /// whether it is already so, can't run here, or will run.
    static func preview(_ scene: SceneProfile, state: SceneState) -> [SceneStepResult] {
        steps(scene).map { step in
            switch step {
            case .launch(let app):
                return .init(step: step, outcome: state.runningBundleIDs.contains(app.bundleID) ? .already : .done(nil))
            case .pages, .windows: return .init(step: step, outcome: .done(nil))
            case .folders(let paths): return .init(step: step, outcome: state.exists(paths))
            case .files(let files): return .init(step: step, outcome: state.exists(files.paths))
            case .terminals(let folders): return .init(step: step, outcome: state.exists(folders.paths))
            case .layout(let name):
                return .init(step: step, outcome: state.layoutNames.contains(name) ? .done(nil) : .skipped("no layout named “\(name)” in Window Tiling"))
            case .audio(let target):
                guard let found = SceneAudio.resolve(target, in: state.outputs) else {
                    return .init(step: step, outcome: .skipped("\(target.name) isn't connected"))
                }
                if found.ambiguous { return .init(step: step, outcome: .skipped("more than one output is named \(target.name); choose it again")) }
                return .init(step: step, outcome: found.uid == state.currentOutputUID ? .already : .done(nil))
            case .appearance(let mode):
                return .init(step: step, outcome: (mode == .dark) == state.isDark ? .already : .done(nil))
            case .keepAwake:
                return .init(step: step, outcome: state.keepAwakeActive ? .already : .done(nil))
            case .quit(let app):
                return .init(step: step, outcome: state.runningBundleIDs.contains(app.bundleID) ? .done(nil) : .already)
            }
        }
    }
}

/// The scenes, in Application Support/AllOfMacOS/Scenes/scenes.json
/// (an unreadable file is kept aside, never saved over).
@MainActor
final class SceneStore: ObservableObject {
    static let shared = SceneStore(url: SceneStore.defaultURL)

    @Published private(set) var scenes: [SceneProfile] = []
    @Published private(set) var problem: FocusDataProblem?
    let url: URL?
    private var blocksSaving = false

    static var defaultURL: URL? {
        if PresetManager.isRunningTests { return nil }
        if let preview = PresetManager.previewDirectory { return preview.appendingPathComponent("Scenes/scenes.json") }
        return AOMSupportDirectory.file("Scenes/scenes.json")
    }

    init(url: URL?) {
        self.url = url
        guard let url else { return }
        let loaded = AOMCheckedFile.load(url, owner: "Scenes") { try JSONDecoder().decode([SceneProfile].self, from: $0) }
        scenes = loaded.value ?? []
        if PresetManager.isUIPreview, scenes.isEmpty {
            var coding = SceneProfile(name: "Coding")
            coding.launchApps = [SceneApp(bundleID: "com.apple.Terminal", name: "Terminal"), SceneApp(bundleID: "com.apple.Safari", name: "Safari")]
            coding.layoutName = "Two up"
            coding.appearance = .dark
            coding.keepAwakeMinutes = 120
            coding.quitApps = [SceneApp(bundleID: "com.apple.Music", name: "Music")]
            scenes = [coding]
        }
        problem = loaded.problem("Your scenes")
        blocksSaving = problem?.blocksSaving == true
    }

    /// What kept it from being saved, in words; nil when it is on the disk.
    /// 9.6.2: a full disk closed the editor, and the scene was gone with the next start.
    @discardableResult
    func save(_ scene: SceneProfile) -> String? {
        var all = scenes
        if let index = all.firstIndex(where: { $0.id == scene.id }) { all[index] = scene } else { all.append(scene) }
        if let url {
            guard !blocksSaving else { return "AOM can’t read the saved scenes and doesn’t write over them." }
            do { try FilesAtomicWriter.writeNow(Self.data(all), to: url) } catch { return error.localizedDescription }
        }
        scenes = all
        return nil
    }

    private static func data(_ scenes: [SceneProfile]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(scenes)
    }

    func delete(_ id: UUID) {
        scenes.removeAll { $0.id == id }
        write()
    }

    /// Back where it was in the list.
    func restore(_ scene: SceneProfile, at index: Int) {
        guard !scenes.contains(where: { $0.id == scene.id }) else { return }
        scenes.insert(scene, at: min(max(index, 0), scenes.count))
        write()
    }

    private func write() {
        guard let url, !blocksSaving else { return }
        guard let data = try? Self.data(scenes) else { return }
        FilesAtomicWriter.write(data, to: url)
    }
}

/// Runs scenes one at a time.
@MainActor
final class SceneRunner: ObservableObject {
    static let shared = SceneRunner()

    @Published private(set) var runningID: UUID?
    @Published private(set) var current: SceneStep?
    /// The last run of each scene.
    @Published private(set) var results: [UUID: [SceneStepResult]] = [:]
    private var task: Task<Void, Never>?

    var isRunning: Bool { runningID != nil }

    /// Runs every step, or (`only`) the ones named — Run Failed Steps.
    func run(_ scene: SceneProfile, only: Set<String>? = nil, done: (([SceneStepResult]) -> Void)? = nil) {
        guard runningID == nil else { GestureHUD.shared.show(title: "A Scene Is Running", detail: "Wait for it, or cancel it first."); return }
        runningID = scene.id
        let steps = ScenePlanner.steps(scene).filter { only?.contains($0.id) ?? true }
        task = Task { [weak self] in
            var out: [SceneStepResult] = []
            for group in ScenePlanner.groups(steps) {
                guard let self else { return }
                if Task.isCancelled {
                    out += group.map { .init(step: $0, outcome: .cancelled) }
                    continue
                }
                out += await self.perform(group)
            }
            guard let self else { return }
            var merged = self.results[scene.id] ?? []
            if only != nil {
                for result in out {
                    if let index = merged.firstIndex(where: { $0.id == result.id }) { merged[index] = result } else { merged.append(result) }
                }
            } else {
                merged = out
            }
            self.results[scene.id] = merged
            self.current = nil
            self.runningID = nil
            self.task = nil
            let failed = out.filter(\.isFailure).count
            let skipped = out.filter { if case .skipped = $0.outcome { return true }; return false }.count
            GestureHUD.shared.show(title: scene.name,
                                   detail: failed == 0 && skipped == 0 ? "Ready — \(out.count) step\(out.count == 1 ? "" : "s")"
                                       : "\(out.count - failed - skipped) done · \(skipped) skipped · \(failed) failed")
            GestureLog.shared.logFromAnyThread("Scene \(scene.name): " + out.map(\.line).joined(separator: "; "), level: .action)
            done?(out)
        }
    }

    func cancel() { task?.cancel() }

    private func perform(_ group: [SceneStep]) async -> [SceneStepResult] {
        current = group.first
        var results = [SceneStepResult?](repeating: nil, count: group.count)
        await withTaskGroup(of: (Int, SceneStepResult.Outcome).self) { tasks in
            for (index, step) in group.enumerated() {
                tasks.addTask { @MainActor in (index, await self.perform(step)) }
            }
            for await (index, outcome) in tasks {
                results[index] = .init(step: group[index], outcome: outcome)
                // The one it still waits for.
                current = results.firstIndex { $0 == nil }.map { group[$0] } ?? current
            }
        }
        return results.compactMap { $0 }
    }

    private func perform(_ step: SceneStep) async -> SceneStepResult.Outcome {
        switch step {
        case .launch(let app): return await launch(app)
        case .pages(let browser): return await SceneOpener.pages(browser) { await self.launch($0) }
        case .folders(let paths): return await SceneOpener.folders(paths)
        case .files(let files): return await SceneOpener.files(files)
        case .terminals(let folders): return await SceneOpener.terminals(folders)
        case .windows(let windows): return await SceneOpener.place(windows)
        case .layout(let name): return await arrange(name)
        case .audio(let target):
            // Read afresh: AirPods connected a moment ago aren't in the 0.5 s cache yet.
            AudioOutputService.invalidateDeviceCache()
            let state = SceneState.live()
            guard let found = SceneAudio.resolve(target, in: state.outputs) else { return .skipped("\(target.name) isn't connected") }
            if found.ambiguous { return .skipped("more than one output is named \(target.name)") }
            if found.uid == state.currentOutputUID { return .already }
            return await withCheckedContinuation { continuation in
                AudioOutputService.shared.select(name: target.name, uid: found.uid) { ok in
                    continuation.resume(returning: ok ? .done(nil) : .failed("macOS didn't switch the output"))
                }
            }
        case .appearance(let mode):
            let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            if (mode == .dark) == dark { return .already }
            let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(mode == .dark ? "true" : "false")"
            return await withCheckedContinuation { continuation in
                AppleEventScripts.run(script, action: "Scene Appearance", timeout: 5) { ok in
                    continuation.resume(returning: ok ? .done(nil) : .failed("System Events didn't answer (Automation permission)"))
                }
            }
        case .keepAwake(let minutes):
            // One assertion: a Keep Awake already running is kept.
            if KeepAwakeService.shared.isActive { return .already }
            return KeepAwakeService.shared.start(minutes: minutes == 0 ? nil : minutes, keepDisplay: false) ? .done(nil) : .failed("macOS refused")
        case .quit(let app): return await quit(app)
        }
    }

    private func launch(_ app: SceneApp) async -> SceneStepResult.Outcome {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        // Open with a window already: nothing to do. Open without one
        // (Safari or Terminal with every window closed): opening it again
        // sends the reopen event, which makes a new window, and the scene
        // waits for it like a launch (7.3 review; activate() alone didn't).
        if let running {
            let isReady = app.waitsForWindow ? await windows.owners().contains(running.processIdentifier) : true
            if isReady { return .already }
        }
        guard let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else {
            return .failed("\(app.name) isn't installed")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = running != nil
        let opened: NSRunningApplication? = await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { running, _ in
                continuation.resume(returning: running)
            }
        }
        guard let opened else { return .failed("macOS didn't open it") }
        guard app.waitsForWindow else { return .done(nil) }
        let start = Date()
        while Date().timeIntervalSince(start) < 8 {
            if Task.isCancelled { return .done("opened; stopped waiting (cancelled)") }
            if await windows.owners().contains(opened.processIdentifier) {
                return .done(String(format: "window after %.1f s", Date().timeIntervalSince(start)))
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return .done("opened; no window within 8 s, so its windows may not be arranged")
    }

    private func arrange(_ name: String) async -> SceneStepResult.Outcome {
        guard WindowManager.shared.layouts.contains(where: { $0.name == name }) else {
            return .skipped("no layout named “\(name)” in Window Tiling")
        }
        // 9.3.1: only what this restore says. One that never began (windows were
        // still being moved) left the words of the last one, "Saved 5 windows.",
        // and the scene took them for its own success.
        var said: String?
        let listening = WindowManager.shared.$lastLayoutResult.dropFirst().sink { said = $0 }
        let ok: Bool = await withCheckedContinuation { continuation in
            WindowManager.shared.restoreLayout(name: name) { continuation.resume(returning: $0) }
        }
        listening.cancel()
        return Self.outcome(ok: ok, said: said)
    }

    /// Pure: what a restored layout means for the scene.
    nonisolated static func outcome(ok: Bool, said: String?) -> SceneStepResult.Outcome {
        guard let said, !said.isEmpty else { return ok ? .done(nil) : .failed("the windows couldn't be moved; try it again in a moment") }
        let some = said.hasPrefix("Restored") && !said.hasPrefix("Restored 0")
        return ok || some ? .done(said) : .failed(said)
    }

    private func quit(_ app: SceneApp) async -> SceneStepResult.Outcome {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        guard !running.isEmpty else { return .already }
        // A polite quit: the app may ask to save, and that is left to the person.
        running.forEach { _ = $0.askToQuit() }
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(200))
            if running.allSatisfy(\.isTerminated) { return .done(nil) }
        }
        return .done("asked to quit; it's still open (it may be asking to save)")
    }

    private let windows = SceneWindows()
}

/// The processes with a normal window on screen. 9.2: the list of every window
/// is read off the main thread, and once for all the apps a scene waits for.
actor SceneWindows {
    private var known: (owners: Set<pid_t>, at: Date)?

    func owners() -> Set<pid_t> {
        if let known, Date().timeIntervalSince(known.at) < 0.15 { return known.owners }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        let owners = Self.owners(in: list ?? [])
        known = (owners, Date())
        return owners
    }

    static func owners(in list: [[String: Any]]) -> Set<pid_t> {
        Set(list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowBounds as String] as? [String: CGFloat])?["Height"] ?? 0) > 60 else { return nil }
            return info[kCGWindowOwnerPID as String] as? pid_t
        })
    }
}
