import ApplicationServices
import Foundation

/// 9.4: how far AOM's Accessibility access goes. From macOS 27.3 it can be for
/// a few chosen apps only. `AXIsProcessTrusted()` is true for those as well, and
/// no key or click arrives then, so what listens to them has to know.
public enum AOMAccessibilityReach: String, Equatable, Sendable {
    case none, some, all

    /// Pure. `everything`: macOS's answer about all apps, nil where it can't be asked.
    public static func of(trusted: Bool, everything: Bool?) -> AOMAccessibilityReach {
        guard trusted || everything == true else { return .none }
        return everything == false ? .some : .all
    }

    public static func now() -> AOMAccessibilityReach {
        of(trusted: AXIsProcessTrusted(), everything: everything(prompts: false))
    }

    /// macOS asks for all apps in a window of its own. False where it has none.
    @discardableResult
    public static func ask() -> Bool { everything(prompts: true) != nil }

    /// Its name in System Settings on this Mac.
    public static var settingsName: String { isDivided ? "System & App Protection Override" : "Accessibility" }

    /// The two kinds of access exist here.
    public static var isDivided: Bool { keys != nil }

    private static func everything(prompts: Bool) -> Bool? {
        guard let keys else { return nil }
        var options: [CFString: Any] = [keys.target: keys.all]
        if prompts { options[kAXTrustedCheckOptionPrompt.takeUnretainedValue()] = true }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// New in macOS 27.3. Looked up by name, so AOM builds and starts without them.
    private static let keys: (target: CFString, all: CFString)? = {
        guard #available(macOS 27.3, *),
              let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (target, all)
    }()

    private static func constant(_ name: String) -> CFString? {
        // RTLD_DEFAULT
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return symbol.assumingMemoryBound(to: Optional<Unmanaged<CFString>>.self).pointee?.takeUnretainedValue()
    }
}
