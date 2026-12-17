import AppKit
import Foundation

/// AppleScript support (CleanShot's cleanshot:// and BTT's AppleScript
/// parity). Every command is translated into the aom:// link that does the
/// same thing and handed to the app's single URL handler, so scripts, links,
/// Shortcuts and MCP share one execution path and its validation.
enum AOMScriptingRoute {
    enum Failure: LocalizedError {
        case unknownMode(String), invalidURL(String), emptyName
        var errorDescription: String? {
            switch self {
            case .unknownMode(let mode): return "Unknown capture mode “\(mode)”."
            case .invalidURL(let text): return "“\(text)” is not a supported aom:// link."
            case .emptyName: return "Give the named trigger’s name."
            }
        }
    }

    static let captureModes: [String: String] = [
        "area": "capture-area", "all in one": "all-in-one", "full screen": "capture-fullscreen",
        "fullscreen": "capture-fullscreen", "window": "capture-window", "previous area": "capture-previous-area",
        "scrolling": "scrolling-capture", "self timer": "self-timer", "text": "capture-text",
        "record screen": "record-screen",
    ]

    static func capture(mode: String?) throws -> URL {
        let key = (mode ?? "area").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: " ")
        guard let host = captureModes[key.isEmpty ? "area" : key] else { throw Failure.unknownMode(mode ?? "") }
        return URL(string: "aom://\(host)")!
    }

    static func runTrigger(named name: String) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.emptyName }
        var parts = URLComponents()
        parts.scheme = "aom"
        parts.host = "trigger"
        parts.queryItems = [URLQueryItem(name: "name", value: trimmed)]
        return parts.url!
    }

    static let restoreQuickAccess = URL(string: "aom://restore-recently-closed")!

    /// Only links the app itself understands are accepted.
    static func validated(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              AOMCaptureDeepLink.parse(url) != nil || AOMAutomationLink.parse(url) != nil else {
            throw Failure.invalidURL(text)
        }
        return url
    }

    @MainActor
    static func perform(_ url: URL) {
        AppDelegate.current?.application(NSApp, open: [url])
    }

    /// Why `run trigger name` cannot run, or nil when exactly one Named
    /// Trigger of that name applies now. 3.4.0 audit: the command handed the
    /// link on and returned at once, so a typo or a name used twice reported
    /// success to the script while nothing ran.
    static func namedTriggerProblem(_ name: String, matches: (String) -> Int) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Failure.emptyName.errorDescription }
        switch matches(trimmed) {
        case 1: return nil
        case 0: return "No named trigger called “\(trimmed)” applies in the front app."
        default: return "More than one named trigger called “\(trimmed)” applies in the front app; give each its own name."
        }
    }
}

/// Shared command plumbing: run on the main actor, report errors to the script.
class AOMScriptCommand: NSScriptCommand {
    /// 8.10 (analysis report P3-3): the base class is never instantiated by
    /// the sdef, but if it were, a script gets an error instead of a crash.
    func route() throws -> URL { throw AOMScriptCommandError.unsupported }

    override func performDefaultImplementation() -> Any? {
        do {
            let url = try route()
            DispatchQueue.main.async { MainActor.assumeIsolated { AOMScriptingRoute.perform(url) } }
        } catch {
            scriptErrorNumber = errOSAGeneralError
            scriptErrorString = error.localizedDescription
        }
        return nil
    }
}

@objc(AOMScriptRunTriggerCommand)
final class AOMScriptRunTriggerCommand: AOMScriptCommand {
    override func route() throws -> URL { try AOMScriptingRoute.runTrigger(named: directParameter as? String ?? "") }

    /// Scripting commands arrive on the main thread, where the triggers live.
    override func performDefaultImplementation() -> Any? {
        let name = directParameter as? String ?? ""
        if let problem = AOMScriptingRoute.namedTriggerProblem(name, matches: { ActionExecutor.namedTriggerCandidates($0).count }) {
            scriptErrorNumber = errOSAGeneralError
            scriptErrorString = problem
            return nil
        }
        return super.performDefaultImplementation()
    }
}

@objc(AOMScriptCaptureCommand)
final class AOMScriptCaptureCommand: AOMScriptCommand {
    override func route() throws -> URL { try AOMScriptingRoute.capture(mode: directParameter as? String) }
}

@objc(AOMScriptRestoreCommand)
final class AOMScriptRestoreCommand: AOMScriptCommand {
    override func route() throws -> URL { AOMScriptingRoute.restoreQuickAccess }
}

@objc(AOMScriptOpenURLCommand)
final class AOMScriptOpenURLCommand: AOMScriptCommand {
    override func route() throws -> URL { try AOMScriptingRoute.validated(directParameter as? String ?? "") }
}

enum AOMScriptCommandError: LocalizedError {
    case unsupported
    var errorDescription: String? { "This command isn’t supported." }
}
