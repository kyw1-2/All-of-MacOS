import AOMCore
import AppKit
import SwiftUI

/// Deliberately a detail window reached from the existing diagnostics drawer.
/// No global event monitor is created, even during the twenty-second session.
struct ShortcutExplanationView: View {
    private enum Choice: Hashable {
        case launcher, quickEntry, rule(UUID)
    }

    @ObservedObject private var recorder = ShortcutDiagnosticSession.shared
    @State private var choices: [Trigger] = []
    @State private var selection: Choice = .launcher
    @State private var work: Task<Void, Never>?
    @State private var expiry: Task<Void, Never>?
    @State private var serial: UUID?
    @State private var scope = ""
    @State private var permissions = ""
    @State private var hasReport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Explain this shortcut").font(.headline)
            Text("Pick one saved AOM shortcut or gesture, then reproduce it in the app where it should work. This only observes AOM’s existing dispatch; it neither intercepts keys nor changes any shortcuts. The selected action can still run normally, so reproduce it only when that action is safe.")
                .foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            Picker("AOM binding", selection: $selection) {
                Text("Launcher").tag(Choice.launcher)
                Text("Quick Entry").tag(Choice.quickEntry)
                ForEach(choices) { trigger in
                    Text("\(trigger.name.isEmpty ? "Unnamed automation" : trigger.name) · \(trigger.input.displayName)")
                        .tag(Choice.rule(trigger.id))
                }
            }.disabled(recorder.running)
            if !scope.isEmpty { Text(scope).font(.callout) }
            if !permissions.isEmpty { Text(permissions).font(.caption).foregroundStyle(AOMColor.textGuide) }
            HStack {
                Button("Refresh Bindings") { stop(retain: false); refresh() }.disabled(recorder.running)
                Spacer()
                Button(recorder.running ? "Stop" : "Start 20-second Diagnosis") {
                    if recorder.running { stop(retain: true) } else { start() }
                }
                .keyboardShortcut(.defaultAction)
            }
            Divider()
            if recorder.running {
                Label("Listening only for this AOM binding…", systemImage: "timer").font(.callout)
            }
            if hasReport, recorder.rows.isEmpty {
                Text("No AOM event was observed. Another app/macOS may have consumed the input, or this binding may not have matched. The other application's identity is unknown.")
                    .font(.callout).foregroundStyle(AOMColor.textGuide)
            } else if hasReport {
                List(recorder.rows) { row in
                    HStack {
                        Text(String(format: "+%.2fs", row.elapsed)).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                        Text(row.stage.rawValue)
                    }.font(.callout)
                }
                if !recorder.running, !recorder.rows.contains(where: { $0.stage == .matched || $0.stage == .wrongScope || $0.stage == .dispatched || $0.stage == .suppressed }) {
                    Text("No matching AOM input was observed. A registration is not proof that another app did or did not consume the shortcut.")
                        .font(.caption).foregroundStyle(AOMColor.textGuide)
                }
            } else {
                Text("No diagnosis has started. No diagnostic input is being collected.").foregroundStyle(AOMColor.textGuide)
                Spacer()
            }
            HStack {
                Button("Open Binding Settings") { openSettings() }
                Spacer()
                Button("Clear") { stop(retain: false) }
                Button("Close") { AOMToolWindows.shared.close("shortcut-explanation") }
            }
        }
        .padding(16)
        .onAppear { refresh() }
        .onChange(of: selection) { _, _ in stop(retain: false) }
        .onDisappear { stop(retain: false) }
        .onReceive(AOMScreenUse.shared.$isInUse) { if !$0 { stop(retain: false) } }
    }

    private func refresh() {
        choices = (AppDelegate.current?.appState?.currentPreset.triggers ?? []).filter { trigger in
            switch trigger.input {
            case .keyboardShortcut, .keySequence, .trackpadGesture, .drawingPattern, .mouseButton, .mouse: true
            case .typedString, .namedTrigger, .systemEvent: false
            }
        }
        if case .rule(let id) = selection, !choices.contains(where: { $0.id == id }) { selection = .launcher }
    }

    private func actualTarget(_ selection: Choice) -> ShortcutDiagnosticSession.Target? {
        switch selection {
        case .launcher: return GlobalHotKeyManager.shared.launcherDiagnosticTarget
        case .quickEntry: return GlobalHotKeyManager.shared.quickEntryDiagnosticTarget
        case .rule(let id):
            guard choices.contains(where: { $0.id == id }) else { return nil }
            return .automation(id)
        }
    }

    private func liveRule(_ id: UUID) -> Trigger? {
        AppDelegate.current?.appState?.currentPreset.triggers.first { $0.id == id }
    }

    private func start() {
        stop(retain: false)
        guard AOMScreenUse.shared.isInUse, !ScreenLock.isLocked, let target = actualTarget(selection) else { return }
        let chosen = selection
        let initialRule: Trigger?
        if case .rule(let id) = chosen {
            guard let saved = choices.first(where: { $0.id == id }), liveRule(id) == saved else { refresh(); return }
            initialRule = saved
        } else { initialRule = nil }
        let token = recorder.begin(target)
        let run = UUID(); serial = run; hasReport = true
        switch target {
        case .launcher(let id):
            let manager = GlobalHotKeyManager.shared
            scope = "Global launcher · " + (manager.registeredLauncher?.displayString ?? "not registered") + (id.map { " · registration #\($0)" } ?? "")
            if id != nil { recorder.note(token, .registered) }
            else if case .failed = manager.status { recorder.note(token, .registrationRefused) }
            else { recorder.note(token, .notRegistered) }
            permissions = "Carbon registration does not require Accessibility or Input Monitoring."
        case .quickEntry(let id):
            let manager = GlobalHotKeyManager.shared
            scope = "Global Quick Entry · " + (manager.registeredQuickEntry?.displayString ?? "not registered") + (id.map { " · registration #\($0)" } ?? "")
            if id != nil { recorder.note(token, .registered) }
            else if case .failed = manager.quickEntryStatus { recorder.note(token, .registrationRefused) }
            else { recorder.note(token, .notRegistered) }
            permissions = "Carbon registration does not require Accessibility or Input Monitoring."
        case .automation(let id):
            if let rule = initialRule {
                let context = rule.activationGroupID != nil ? "configured app group"
                    : (rule.appBundleID.flatMap { $0.isEmpty ? nil : $0 } ?? "global")
                let duplicates = choices.filter { $0.isEnabled && $0.input == rule.input }.count
                scope = "Rule \(id.uuidString.prefix(8)) · \(context) · \(duplicates) enabled binding(s) use this input"
                recorder.note(token, rule.isEnabled && ActionExecutor.triggersByID[id] != nil ? .registered : .notRegistered)
                if !AutomationGate.isOn { recorder.note(token, .suppressed) }
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + ShortcutDiagnosticSession.lifetime
        expiry = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(ShortcutDiagnosticSession.lifetime)) } catch { return }
            // Permission IPC may never answer; the UI expiry is independent
            // of that task and neither late result nor old rows can restart it.
            if serial == run { stop(retain: true) }
        }
        work = Task { @MainActor in
            var initialAccess: [AOMPermissionStatus]?
            while !Task.isCancelled, serial == run, recorder.running,
                  ProcessInfo.processInfo.systemUptime < deadline {
                guard AOMScreenUse.shared.isInUse, !ScreenLock.isLocked else { stop(retain: false); return }
                if case .rule(let id) = chosen {
                    guard liveRule(id) == initialRule else { recorder.note(token, .changed); break }
                    let checks = await Task.detached(priority: .utility) {
                        [AOMPermission.accessibility, .inputMonitoring].map { AOMPermissionCache.read($0) }
                    }.value
                    guard !Task.isCancelled, serial == run, AOMScreenUse.shared.isInUse else { return }
                    if let initialAccess, zip(initialAccess, checks).contains(where: { $0.0 == .granted && $0.1 != .granted }) {
                        stop(retain: false); return
                    }
                    if initialAccess == nil {
                        initialAccess = checks
                        if checks.contains(where: { $0 != .granted }) { recorder.note(token, .permissionMissing) }
                    }
                    permissions = "Accessibility: \(checks[0] == .granted ? "granted" : "not granted") · Input Monitoring: \(checks[1] == .granted ? "granted" : "not granted"). These are platform access checks, not proof of an individual action."
                } else if actualTarget(chosen) != target {
                    recorder.note(token, .changed); break
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            if serial == run { recorder.finish(token); expiry?.cancel(); expiry = nil; work = nil; serial = nil }
        }
    }

    private func stop(retain: Bool) {
        work?.cancel(); work = nil; expiry?.cancel(); expiry = nil; serial = nil
        if retain { recorder.stopCollecting() }
        else { recorder.clear(); hasReport = false; scope = ""; permissions = "" }
    }

    private func openSettings() {
        switch selection {
        case .launcher: AOMSettingsLink.open(AOMSettingsLink.launcherShortcut)
        case .quickEntry: AOMSettingsLink.open(.shortcuts)
        case .rule(let id):
            if let rule = liveRule(id), let app = AppDelegate.current {
                app.appState?.selectedTrigger = rule
                app.showMainWindow(on: .gestures)
            }
        }
    }
}

@MainActor
extension ShortcutExplanationView {
    static func show() {
        AOMToolWindows.shared.show("shortcut-explanation", title: "Explain this Shortcut", size: NSSize(width: 550, height: 470),
                                   minSize: NSSize(width: 460, height: 390), autosave: "AOMShortcutExplanation") {
            ShortcutExplanationView()
        }
    }
}
