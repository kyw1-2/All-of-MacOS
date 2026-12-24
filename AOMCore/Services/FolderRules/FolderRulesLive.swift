import AppKit
import Foundation

/// The live environment's ties to AppKit and the Automation engine. Each one
/// hops to the main thread; runs call them from the engine's own queue.
/// 7.54: the Automation engine and the administrator prompt are the app's
/// (`AOMAppHooks`).
public enum FolderRulesLive {
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Value
        init(_ value: Value) { stored = value }
        var value: Value {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }

    public static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { work() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { work() } }
    }

    /// A question to the person, from a run. 9.3.1: asked from the run loop, not
    /// through the main queue, which stands still while one of its blocks waits:
    /// until "Replace …?" was answered, whatever AOM does there waited as well,
    /// and a rule asks while nobody is at the Mac.
    private static func ask<T: Sendable>(else none: T, _ question: @escaping @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { question() } }
        let answer = Box(none)
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            answer.value = MainActor.assumeIsolated { question() }
            done.signal()
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        done.wait()
        return answer.value
    }

    public static func open(_ file: URL, with app: URL?) -> Bool {
        guard let app else { return onMain { NSWorkspace.shared.open(file) } }
        // 6.5: check first. Asking LaunchServices to open with an app that is
        // gone still started an open, which macOS reported in its own alert
        // (the unit test's deleted temp file surfaced as a Finder dialog).
        guard isLaunchableApp(app) else { return false }
        let done = DispatchSemaphore(value: 0)
        let opened = Box(false)
        onMain {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration) { _, error in
                opened.value = error == nil
                done.signal()
            }
        }
        // Main cannot wait for the completion: it may need main, and a 30 s
        // stall is worse. 3.4.44: instead of reporting success blindly, check
        // that the app is still there to open the file with.
        if Thread.isMainThread { return true }
        guard done.wait(timeout: .now() + 30) == .success else { return false }
        return opened.value
    }

    static func isLaunchableApp(_ app: URL) -> Bool {
        guard let bundle = Bundle(url: app) else { return false }
        return bundle.bundleIdentifier != nil && bundle.executableURL.map { FileManager.default.isExecutableFile(atPath: $0.path) } == true
    }

    public static func isRunning(_ app: URL) -> Bool {
        let path = app.standardizedFileURL.path
        return onMain {
            NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL.path == path }
        }
    }

    /// The variables an automation reads as `{{var:FolderRuleFile}}` and
    /// `{{var:FolderRuleFileName}}`.
    public static let fileVariable = "FolderRuleFile"
    public static let fileNameVariable = "FolderRuleFileName"

    /// Runs an automation's actions the way the editor's test run does, after
    /// the Pause AOM check, and waits for it to finish (at most 5 minutes).
    public static func runAutomation(id: UUID, name: String, file: URL) -> Result<Void, FolderRuleFailure> {
        let label = name.isEmpty ? "The automation" : "“\(name)”"
        let done = DispatchSemaphore(value: 0)
        let outcome = Box<Result<Void, FolderRuleFailure>>(.failure(FolderRuleFailure("\(label) didn't finish within 5 minutes.")))
        let started: Bool = onMain {
            guard AOMAppHooks.automationIsOn() else {
                outcome.value = .failure(FolderRuleFailure("AOM is paused, so \(label) didn't run."))
                return false
            }
            let variables = [(name: fileVariable, value: file.path), (name: fileNameVariable, value: file.lastPathComponent)]
            let running = AOMAppHooks.runAutomation(id, variables) { ok in
                outcome.value = ok ? .success(()) : .failure(FolderRuleFailure("\(label) didn't finish (it may already be running)."))
                done.signal()
            }
            guard running else {
                outcome.value = .failure(FolderRuleFailure("\(label) is turned off or was deleted."))
                return false
            }
            return true
        }
        guard started else { return outcome.value }
        if Thread.isMainThread { return .success(()) }
        _ = done.wait(timeout: .now() + 300)
        return outcome.value
    }

    static func confirmReplace(_ appName: String) -> FolderRuleReplaceChoice {
        ask(else: .cancel) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Replace “\(appName)” in Applications?"
            alert.informativeText = "The installed copy moves to the Trash, where you can put it back. Keep Both installs the new one beside it."
            alert.addButton(withTitle: "Replace").hasDestructiveAction = true
            alert.addButton(withTitle: "Keep Both")
            alert.addButton(withTitle: "Cancel")
            switch AOMOverlayActivation.runModal(alert) {
            case .alertFirstButtonReturn: return .replace
            case .alertSecondButtonReturn: return .keepBoth
            default: return .cancel
            }
        }
    }

    /// The manual install's question when one disk image holds several apps.
    public static func chooseApp(_ apps: [URL]) -> URL? {
        ask(else: nil) {
            let alert = NSAlert()
            alert.messageText = "Which app do you want to install?"
            alert.informativeText = "This disk image holds \(apps.count) apps."
            let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
            for app in apps { popup.addItem(withTitle: app.deletingPathExtension().lastPathComponent) }
            popup.setAccessibilityLabel("App to install")
            alert.accessoryView = popup
            alert.addButton(withTitle: "Install")
            alert.addButton(withTitle: "Cancel")
            guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return nil }
            let index = popup.indexOfSelectedItem
            return apps.indices.contains(index) ? apps[index] : nil
        }
    }

    static func copyAsAdministrator(_ source: URL, _ destination: URL) -> FolderRuleFailure? {
        let app = destination.deletingPathExtension().lastPathComponent
        switch AOMAppHooks.runAsAdministrator("/usr/bin/ditto", [source.path, destination.path], "install “\(app)” in Applications") {
        case .done: return nil
        case .cancelled: return FolderRuleFailure("Cancelled at the administrator prompt.")
        case .failed(let message): return FolderRuleFailure(message)
        }
    }
}
