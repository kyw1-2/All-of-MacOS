import AOMCore
import AppKit
import AVFoundation
import Carbon
import Combine
import os
import Speech
import SwiftUI

enum DictationSettings {
    static let shortcutKey = "AOMDictationShortcut"
    static let languageKey = "AOMDictationLanguage"
    static let vocabularyKey = "AOMDictationVocabulary"
    static let cleanupKey = "AOMDictationCleanup"
    static let appStylesKey = "AOMDictationAppStyles"
    static let historyKey = "AOMDictationHistory"

    enum Shortcut: String, CaseIterable {
        case off, hold, function
        var title: String {
            switch self {
            case .off: "Off"
            case .hold: "Hold ⌃⌥D"
            case .function: "Press fn twice"
            }
        }
    }

    static var shortcut: Shortcut {
        UserDefaults.standard.string(forKey: shortcutKey).flatMap(Shortcut.init(rawValue:)) ?? .hold
    }

    static var systemDictationIsOff: Bool {
        let prefs = UserDefaults(suiteName: "com.apple.speech.recognition.AppleSpeechRecognition.prefs")
        // An unknown preference must not claim the system's fn shortcut.
        if let enabled = prefs?.object(forKey: "DictationIMMasterDictationEnabled") as? Bool { return !enabled }
        return UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleDictationAutoEnable") as? Bool == false
    }

    static var locale: Locale {
        let chosen = UserDefaults.standard.string(forKey: languageKey)
        if let chosen, chosen != "auto" { return Locale(identifier: chosen) }
        let koreanKeyboard = InputSources.currentID()?.lowercased().contains("korean") == true
        return Locale(identifier: koreanKeyboard ? "ko-KR" : "en-US")
    }

    enum Style: String, CaseIterable, Identifiable {
        case natural, concise, formal
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var instruction: String {
            switch self {
            case .natural: "Keep the speaker’s tone."
            case .concise: "Use a concise style."
            case .formal: "Use a formal style."
            }
        }
    }

    static var appStyles: [String: String] {
        UserDefaults.standard.dictionary(forKey: appStylesKey) as? [String: String] ?? [:]
    }

    static var vocabulary: [String] {
        Array((UserDefaults.standard.stringArray(forKey: vocabularyKey) ?? []).prefix(100))
    }
}

@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()
    @Published private(set) var shortcutStatus = ""

    private var engine: AVAudioEngine?
    private var session: DictationSpeechSession?
    private var preparation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var delivery: Task<Void, Never>?
    private var app: NSRunningApplication?
    private var target: TextSelectionElement?
    private var id: UUID?
    private var cancelled: OSAllocatedUnfairLock<Bool>?
    private var latest = ""
    private var stopping = false
    private var panel: NSPanel?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var lastFn: TimeInterval?
    private var fnHeld = false
    private var fnWait: Task<Void, Never>?
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var activationObserver: NSObjectProtocol?
    private var screenUse: AnyCancellable?
    private var accessChanges: AnyCancellable?
    private var microphoneCheck: Timer?
    private var inUse = true
    /// The input device changed (AirPods, a dock, sleep): AVAudioEngine stops and the recognizer hears silence.
    private var configurationObserver: NSObjectProtocol?

    private var registered: DictationSettings.Shortcut?

    /// Every setting that changes comes here. 9.2: the same shortcut stays
    /// registered; it was taken away and registered again each time.
    func refreshShortcut() {
        let shortcut = DictationSettings.shortcut
        guard shortcut != registered || shortcut == .function else { return }
        unregisterShortcut()
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        registered = shortcut
        switch shortcut {
        case .off: shortcutStatus = ""
        case .function:
            shortcutStatus = DictationSettings.systemDictationIsOff
                ? "Double-press fn to start, then press fn to finish."
                : "Turn off macOS Dictation in Keyboard settings before using fn."
        case .hold:
            var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                guard let key = EventHotKeyID.read(from: event),
                      key.signature == 0x414F4D44 else { return OSStatus(eventNotHandledErr) }
                let controller = Unmanaged<DictationController>.fromOpaque(context).takeUnretainedValue()
                let pressed = GetEventKind(event) == kEventHotKeyPressed
                DispatchQueue.main.async {
                    guard controller.registered == .hold, DictationSettings.shortcut == .hold else { return }
                    if pressed { _ = controller.start() } else { _ = controller.finish() }
                }
                return noErr
            }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
            let id = EventHotKeyID(signature: 0x414F4D44, id: 1)
            let result = status == noErr ? RegisterEventHotKey(2, UInt32(controlKey | optionKey), id,
                                                               GetApplicationEventTarget(), 0, &hotkey) : status
            shortcutStatus = result == noErr ? "Hold ⌃⌥D to speak, then release to insert." : "Couldn’t register ⌃⌥D (\(result))."
            if result != noErr { registered = nil }
        }
        refreshMonitors()
    }

    private func unregisterShortcut() {
        fnWait?.cancel(); fnWait = nil
        if let hotkey { UnregisterEventHotKey(hotkey); self.hotkey = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        registered = nil
        lastFn = nil
        fnHeld = false
    }

    private func refreshMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        let watchesFn = registered == .function
        if watchesFn || id != nil {
            if screenUse == nil {
                accessChanges = NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityLost)
                    .merge(with: NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityRecovered))
                    .sink { [weak self] note in
                        guard let self else { return }
                        self.fnHeld = false
                        self.fnWait?.cancel(); self.fnWait = nil; self.lastFn = nil
                        if note.name == PermissionWatchdog.accessibilityLost, self.id != nil {
                            self.stopUndelivered("Accessibility access was removed.")
                        } else { self.refreshMonitors() }
                    }
                inUse = AOMScreenUse.shared.isInUse
                screenUse = AOMScreenUse.shared.$isInUse.dropFirst().sink { [weak self] active in
                    guard let self else { return }
                    self.inUse = active
                    if !active {
                        self.fnHeld = false
                        self.fnWait?.cancel(); self.fnWait = nil; self.lastFn = nil
                        if self.id != nil { self.stopUndelivered(); return }
                    }
                    self.refreshMonitors()
                }
            }
        } else { screenUse = nil; accessChanges = nil }
        guard inUse else { return }
        // 9.2: keys while dictating, for Escape, and for a moment after an fn,
        // which another key makes no double press of. Each key pressed in any
        // app came to the main thread all day.
        let watchesKeys = id != nil || lastFn != nil
        guard watchesFn || watchesKeys else { return }
        var mask: NSEvent.EventTypeMask = watchesFn ? .flagsChanged : []
        if watchesKeys { mask.insert(.keyDown) }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(type: event.type, code: event.keyCode, down: event.modifierFlags.contains(.function),
                             at: event.timestamp) == true ? nil : event
            }
        }
        guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type, code = event.keyCode, down = event.modifierFlags.contains(.function), time = event.timestamp
            DispatchQueue.main.async { _ = self?.handle(type: type, code: code, down: down, at: time) }
        }
    }

    private func handle(type: NSEvent.EventType, code: UInt16, down: Bool, at time: TimeInterval) -> Bool {
        guard inUse else { return false }
        if type == .keyDown {
            if lastFn != nil { endFnPress() }
            if code == 53, id != nil { cancel(); return true }
        }
        guard type == .flagsChanged, code == 63, registered == .function,
              DictationSettings.shortcut == .function, DictationSettings.systemDictationIsOff else { return false }
        defer { fnHeld = down }
        guard down, !fnHeld else { return false }
        if id != nil { return finish() }
        if let lastFn, time - lastFn <= 0.35 {
            self.lastFn = nil
            return start()
        }
        lastFn = time
        refreshMonitors()
        fnWait?.cancel()
        fnWait = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.endFnPress() }
        }
        return false
    }

    /// One fn stayed one, or another key came: no need to hear of keys.
    private func endFnPress() {
        fnWait?.cancel()
        fnWait = nil
        lastFn = nil
        // Not while the monitor that called this is still running.
        AOMMain.async { [weak self] in self?.refreshMonitors() }
    }

    func authorize() async -> Bool {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return false }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        if #available(macOS 26, *), allowed { return true }
        guard allowed else { return false }
        return await Self.speechAuthorization()
    }

    static func speechAuthorization() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        default:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        }
    }

    @discardableResult
    func start() -> Bool {
        guard id == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview,
              AutomationGate.isOn, AOMScreenUse.shared.isInUse, !IsSecureEventInputEnabled(), !InputSourceBadge.screenIsLocked,
              let app = NSWorkspace.shared.frontmostApplication,
              !TriggerSuppression.shared.isPaused, !TriggerSuppression.shared.isPaused(forApp: app.bundleIdentifier) else { return false }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            GestureHUD.shared.show(title: "Dictation", detail: "Allow microphone access in Settings › Typing & Input first.", kind: .permission)
            return false
        }
        let id = UUID()
        self.id = id
        cancelled = OSAllocatedUnfairLock(initialState: false)
        self.app = app
        latest = ""
        stopping = false
        // "Listening…" only once audio is really captured: words spoken
        // while the recognizer is still loading would be lost.
        showHUD("Preparing…")
        refreshMonitors()
        let check = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.id == id, !self.stopping, self.delivery == nil else { return }
                _ = self.checkMicrophone()
            }
        }
        check.tolerance = 0.2
        microphoneCheck = check
        RunLoop.main.add(check, forMode: .common)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.targetIsCurrent == false { self?.stopUndelivered() } }
        }
        preparation = Task { [self] in
            do {
                let pid = app.processIdentifier
                let anchor = await withCheckedContinuation { continuation in
                    TextSelectionReader.queue.async { continuation.resume(returning: TextSelectionReader.readAnchor(pid: pid)) }
                }
                guard self.id == id, !Task.isCancelled else { return }
                if anchor?.isBlocked == true { cancel(); return }
                target = anchor?.isTextTarget == true ? anchor?.element : nil
                let (engine, format) = try await Self.onEngineQueue { () throws -> (AVAudioEngine, AVAudioFormat) in
                    let engine = AVAudioEngine()
                    let format = engine.inputNode.outputFormat(forBus: 0)
                    guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationError.noInput }
                    return (engine, format)
                }
                guard self.id == id, !Task.isCancelled else { return }
                let input = engine.inputNode
                // An input can disappear during authorization or model preparation,
                // long before the tap using this format is installed.
                configurationObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.failed(DictationError.inputChanged, id: id) }
                }
                let update: (String, Bool) -> Void = { [weak self] in self?.update($0, final: $1, id: id) }
                let failed: (Error) -> Void = { [weak self] in self?.failed($0, id: id) }
                let locale = DictationSettings.locale
                let vocabulary = DictationSettings.vocabulary
                let speech: DictationSpeechSession
                if #available(macOS 26, *),
                   let analyzer = try? await AnalyzerDictationSpeech.prepare(locale: locale, vocabulary: vocabulary,
                                                                              update: update, fail: failed) {
                    speech = analyzer
                } else {
                    guard await DictationController.speechAuthorization() else { throw DictationError.speech }
                    speech = try LegacyDictationSpeech(locale: locale, vocabulary: vocabulary, update: update, fail: failed)
                }
                guard self.id == id, !Task.isCancelled else { speech.cancel(); return }
                self.session = speech
                let stillCurrent = try await Self.onEngineQueue { input.outputFormat(forBus: 0).isEqual(format) }
                guard self.id == id, !Task.isCancelled else { return }
                guard checkMicrophone() else { return }
                guard stillCurrent else { throw DictationError.inputChanged }
                try await speech.start(input: input, format: format)
                guard self.id == id, !Task.isCancelled, delivery == nil, checkMicrophone() else {
                    input.removeTap(onBus: 0)
                    speech.cancel()
                    return
                }
                do { try await Self.onEngineQueue { try engine.start() } }
                catch { Self.stop(engine); throw error }
                guard self.id == id, !Task.isCancelled, delivery == nil, checkMicrophone() else { Self.stop(engine); return }
                self.engine = engine
                if !stopping { showHUD(latest.isEmpty ? "Listening…" : latest) }
            } catch { failed(error, id: id) }
        }
        return true
    }

    @discardableResult
    func finish() -> Bool {
        guard let id, !stopping, checkMicrophone() else { return false }
        guard engine != nil else {
            // Let go before the recognizer was ready: nothing was recorded.
            cancel()
            GestureHUD.shared.show(title: "Dictation", detail: "Wait until “Listening…” appears, then speak.", kind: .busy)
            return true
        }
        stopping = true
        // What was said is all there once the microphone is let go.
        stopCapture { [weak self] in
            guard let self, self.id == id else { return }
            self.session?.finish()
        }
        showHUD(latest.isEmpty ? "Finishing…" : latest)
        deadline = Task {
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            update(latest, final: true, id: id)
        }
        return true
    }

    private var targetIsCurrent: Bool {
        guard inUse, let app, !app.isTerminated, !IsSecureEventInputEnabled(), !InputSourceBadge.screenIsLocked else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    private func update(_ text: String, final: Bool, id: UUID) {
        guard self.id == id, delivery == nil, stopping || checkMicrophone() else { return }
        latest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard final else { showHUD(latest.isEmpty ? "Listening…" : latest); return }
        guard !latest.isEmpty else { cancel(); return }
        guard let app, let cancelled, targetIsCurrent else { stopUndelivered(); return }
        deadline?.cancel()
        stopCapture()
        let raw = latest
        let original = target
        let style = app.bundleIdentifier.flatMap { DictationSettings.appStyles[$0] }.flatMap(DictationSettings.Style.init(rawValue:)) ?? .natural
        delivery = Task {
            let text = await Self.cleaned(raw, style: style)
            guard self.id == id, !Task.isCancelled else { return }
            guard targetIsCurrent else { stopUndelivered(); return }
            let pid = app.processIdentifier
            let insertion: Insertion = await withCheckedContinuation { continuation in
                TextSelectionReader.queue.async {
                    guard let focused = TextSelectionReader.readAnchor(pid: pid) else {
                        continuation.resume(returning: original == nil ? .paste : .blocked)
                        return
                    }
                    if cancelled.withLock({ $0 }) || focused.isBlocked || (original != nil && !focused.element.isSame(as: original)) {
                        continuation.resume(returning: .blocked)
                    } else if focused.isTextTarget,
                              TextSelectionReader.insertText(text, in: focused.element) {
                        continuation.resume(returning: .written)
                    } else {
                        continuation.resume(returning: .paste)
                    }
                }
            }
            guard self.id == id, !Task.isCancelled else { return }
            // Written already is delivered, whatever is in front by now.
            guard insertion == .written || targetIsCurrent else { stopUndelivered(); return }
            switch insertion {
            case .written: inserted(text, id: id)
            case .paste:
                TextActionPasteboard.paste(text, into: app) { success in
                    guard self.id == id else { return }
                    if success { self.inserted(text, id: id) } else { self.stopUndelivered("the words couldn’t be pasted into this app.") }
                }
            case .blocked: stopUndelivered()
            }
        }
    }

    private enum Insertion { case written, paste, blocked }

    /// What was said has nowhere to go: another app or field came to the
    /// front, or a password field did. 9.3.1: says so; the words were gone and
    /// the capsule with them, as after a dictation that worked.
    private func stopUndelivered(_ why: String = "the text field was left before the words were ready.") {
        let lost = !latest.isEmpty
        cancel()
        guard lost else { return }
        GestureHUD.shared.show(title: "Dictation", detail: "Nothing was typed: \(why)", kind: .failure)
    }

    private func inserted(_ text: String, id: UUID) {
        guard self.id == id else { return }
        if UserDefaults.standard.bool(forKey: DictationSettings.historyKey) {
            Task.detached(priority: .utility) { try? DictationHistory.append(text) }
        }
        cancel()
    }

    private func failed(_ error: Error, id: UUID) {
        guard self.id == id else { return }
        if stopping, !latest.isEmpty { update(latest, final: true, id: id); return }
        cancel()
        GestureHUD.shared.show(title: "Dictation", detail: error.localizedDescription, kind: .failure)
    }

    /// 9.2: an audio engine waits for Core Audio while it is made, started and
    /// stopped, with a Bluetooth microphone for a good part of a second; AOM
    /// waited with it.
    private static let engineQueue = DispatchQueue(label: "com.kyw.allofmacos.dictation-engine", qos: .userInitiated)

    private static func onEngineQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            engineQueue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private static func stop(_ engine: AVAudioEngine, then: (@MainActor () -> Void)? = nil) {
        engineQueue.async {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            if let then { AOMMain.async(then) }
        }
    }

    private func checkMicrophone() -> Bool {
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .authorized else { return true }
        cancel()
        GestureHUD.shared.show(title: "Dictation", detail: "Microphone access was removed.", kind: .permission)
        return false
    }

    private func stopCapture(then: (@MainActor () -> Void)? = nil) {
        microphoneCheck?.invalidate(); microphoneCheck = nil
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        guard let engine else { then?(); return }
        self.engine = nil
        Self.stop(engine, then: then)
    }

    func cancel() {
        cancelled?.withLock { $0 = true }
        cancelled = nil
        id = nil
        stopCapture()
        preparation?.cancel()
        preparation = nil
        deadline?.cancel()
        deadline = nil
        delivery?.cancel()
        delivery = nil
        session?.cancel()
        session = nil
        app = nil
        target = nil
        latest = ""
        placing?.cancel()
        placing = nil
        // 9.3.1: let go of with its view; it was kept from the first
        // dictation until AOM quit.
        panel?.orderOut(nil)
        panel = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        refreshMonitors()
    }

    func stop() {
        unregisterShortcut()
        cancel()
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
    }

    /// 7.27: one hosting view for the whole dictation, updated through this
    /// model. Partial results arrive 10–30 times a second and each one used
    /// to build a new SwiftUI hierarchy.
    private let hud = DictationHUDModel()

    /// 7.27: the capsule grows with the text (it was 120 pt, cutting it at
    /// about 12 characters), up to 340 pt.
    nonisolated static func hudWidth(for text: String) -> CGFloat {
        let font = NSFont.preferredFont(forTextStyle: .callout)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return min(340, max(120, ceil(textWidth) + 18 + 16 + 8))
    }

    /// The end of what was said is what the capsule has room for. 9.2: a
    /// minute of speech was measured whole 10–30 times a second.
    nonisolated static func shownEnd(of text: String) -> String {
        text.utf16.count > 120 ? String(text.suffix(80)) : text
    }

    private func showHUD(_ whole: String) {
        let text = Self.shownEnd(of: whole)
        let size = CGSize(width: Self.hudWidth(for: text), height: 36)
        let panel: NSPanel
        if let existing = self.panel {
            panel = existing
        } else {
            panel = AOMHUDWindow.passivePanel(size: size, level: .popUpMenu, position: [], lazy: true)
            self.panel = panel
        }
        hud.text = text
        hud.width = size.width
        if panel.contentView as? NSHostingView<DictationHUDView> == nil {
            panel.contentView = NSHostingView(rootView: DictationHUDView(model: hud))
        }
        if !panel.isVisible {
            // 9.2: once the app in front has said where the caret is, which
            // the main thread waited for, or a tenth of a second is over.
            guard placing == nil else { return }
            placing = Task { [weak self] in
                let caret = await InputSourceBadge.caretRect()
                guard let self, !Task.isCancelled else { return }
                placing = nil
                let anchor = caret ?? CGRect(origin: NSEvent.mouseLocation, size: .zero)
                let frame = InputSourceBadgeLogic.frame(size: CGSize(width: hud.width, height: 36), anchor: anchor, isCaret: caret != nil,
                                                        screens: NSScreen.screens.map(\.visibleFrame))
                panel.setFrame(frame, display: false)
                panel.orderFrontRegardless()
            }
        } else if abs(panel.frame.width - size.width) > 0.5 {
            var frame = panel.frame
            frame.size.width = size.width
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })?.visibleFrame,
               frame.maxX > screen.maxX { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
            panel.setFrame(frame, display: true)
        }
    }
    private var placing: Task<Void, Never>?

    private static func cleaned(_ transcript: String, style: DictationSettings.Style) async -> String {
        guard UserDefaults.standard.bool(forKey: DictationSettings.cleanupKey) else { return transcript }
        var answer = ""
        do {
            let prompt = "Remove fillers and fix punctuation while keeping the original language, meaning and terminology. \(style.instruction) Return only the edited text."
            for try await piece in AOMAppleIntelligence.stream(system: prompt, turns: [.init(role: .user, text: transcript)]) {
                switch piece {
                case .text(let text): answer += text
                case .snapshot(let text): answer = text
                default: break
                }
            }
        } catch { return transcript }
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? transcript : text
    }
}

final class DictationHUDModel: ObservableObject {
    @Published var text = ""
    @Published var width: CGFloat = 120
}

enum DictationHistory {
    static let directory = AOMSupportDirectory.folder("Dictation")
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    static func prune(now: Date = Date()) {
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for entry in entries where entry.pathExtension == "txt" {
            if let date = try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               now.timeIntervalSince(date) >= lifetime { try? manager.removeItem(at: entry) }
        }
    }

    static func append(_ text: String) throws {
        prune()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try text.write(to: directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("txt"), atomically: true, encoding: .utf8)
    }
}
