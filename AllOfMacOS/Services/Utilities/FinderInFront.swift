import AOMCore
import AppKit
import ApplicationServices

/// 9.4: the Finder now, for what AOM adds to its keys (AOMFrontAppKeys).
enum FinderInFront {
    static let bundleID = "com.apple.finder"

    static var pid: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier }

    /// A name is being edited, or something is typed into the search field.
    static func isTyping(_ finder: pid_t? = pid) -> Bool {
        guard let finder else { return false }
        return AOMAX.focusedElement(timeout: 0.1, pid: finder).flatMap { AOMAX.string($0, kAXRoleAttribute) }.map(ShortcutMenuPress.textRoles.contains) == true
    }

    /// The folder of the window in front; nil for the desktop, a search, Recents. Off the main thread.
    static func folder() -> URL? {
        guard let pid, let link = PaletteLinkResolver.documentLink(pid: pid), link.url.isFileURL else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: link.url.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return link.url
    }
}
