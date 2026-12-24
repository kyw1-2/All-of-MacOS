import AOMCore
import AppKit
import ApplicationServices

/// 9.4: keys pressed while the Finder is in front, for what AOM adds to it. A
/// tool claims a key and says at each press whether it wants it; the first
/// that does gets it, the Finder the rest. The tap is there only while the
/// Finder is in front and a tool has claimed a key.
final class FinderKeys: @unchecked Sendable {
    static let shared = FinderKeys()
    static let finder = "com.apple.finder"

    struct Key: Hashable {
        let code: UInt16
        let modifiers: UInt64
        init(_ code: UInt16, _ modifiers: CGEventFlags) { self.code = code; self.modifiers = modifiers.rawValue & Self.mask }
        fileprivate static let mask = CGEventFlags([.maskCommand, .maskAlternate, .maskControl, .maskShift]).rawValue
        static let paste = Key(9, .maskCommand)
        static let cut = Key(7, .maskCommand)
    }

    struct Claim {
        let id: String
        let key: Key
        /// On the input thread, while the key waits: short. False leaves the key to others.
        let wants: () -> Bool
        /// On the main thread, when it was wanted.
        let run: @MainActor () -> Void
    }

    /// In the order of `rank`: a file that was cut comes before a picture that was copied.
    private let claims = AOMLocked<[(rank: Int, claim: Claim)]>([])
    private var observer: NSObjectProtocol?
    private var tap: (port: CFMachPort, source: CFRunLoopSource)?

    @MainActor func claim(_ claim: Claim, rank: Int = 0) {
        claims.withValue { list in
            list.removeAll { $0.claim.id == claim.id }
            list.append((rank, claim))
            list.sort { $0.rank < $1.rank }
        }
        if observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.front(app?.bundleIdentifier)
            }
        }
        front(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    @MainActor func release(_ id: String) {
        claims.withValue { $0.removeAll { $0.claim.id == id } }
        guard claims.value.isEmpty else { return }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        front(nil)
    }

    private func front(_ bundleID: String?) {
        guard bundleID == Self.finder, !claims.value.isEmpty else { return close() }
        if let tap {
            if CFMachPortIsValid(tap.port) { return }
            close()
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<FinderKeys>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            GestureLog.shared.logFromAnyThread("Keys in the Finder need Accessibility", level: .error)
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return }
        tap = (port, source)
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func close() {
        guard let (port, source) = tap else { return }
        tap = nil
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform {
            CFMachPortInvalidate(port)
            AOMInputThread.shared.remove(source)
        }
    }

    // MARK: On the input thread

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            DispatchQueue.main.async { [weak self] in if let port = self?.tap?.port { CGEvent.tapEnable(tap: port, enable: true) } }
            return .passUnretained(event)
        }
        guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return .passUnretained(event) }
        let key = Key(UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)), event.flags)
        guard let claim = claims.value.first(where: { $0.claim.key == key && $0.claim.wants() })?.claim else { return .passUnretained(event) }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async { MainActor.assumeIsolated { claim.run() } } }
        return nil
    }

    // MARK: The Finder now

    static var pid: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: finder).first?.processIdentifier }

    /// A name is being edited, or something is typed into the search field.
    static func isTyping() -> Bool {
        guard let pid else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let focused = AOMAX.element(app, kAXFocusedUIElementAttribute) else { return false }
        AXUIElementSetMessagingTimeout(focused, 0.15)
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(AOMAX.string(focused, kAXRoleAttribute))
    }

    /// The folder of the window in front; nil for the desktop, a search, Recents. Off the main thread.
    static func folder() -> URL? {
        guard let pid, let link = PaletteLinkResolver.documentLink(pid: pid), link.url.isFileURL else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: link.url.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return link.url
    }
}
