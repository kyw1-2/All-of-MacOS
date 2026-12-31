import AOMCore
import AppKit

enum AppKeysSettings {
    static let enabledKey = "AOMAppKeys"
    private static let modifierKey = "AOMAppKeysModifier", fixedKey = "AOMAppKeysFixed"

    @StoredFlag(AppKeysSettings.enabledKey) static var isOn: Bool
    /// The other letters are for the running apps, by their names.
    @StoredFlag("AOMAppKeysByName", fallback: true) static var byName: Bool

    static var modifier: AppKeysModifier {
        get { UserDefaults.standard.string(forKey: modifierKey).flatMap(AppKeysModifier.init) ?? .rightCommand }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modifierKey) }
    }

    /// Letter → app.
    static var fixed: [Character: String] {
        get {
            let stored = UserDefaults.standard.dictionary(forKey: fixedKey) as? [String: String] ?? [:]
            return Dictionary(stored.compactMap { key, app in key.first.map { ($0, app) } }, uniquingKeysWith: { first, _ in first })
        }
        set { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: newValue.map { (String($0), $1) }), forKey: fixedKey) }
    }
}

/// 9.4: "Open apps with a letter". The right ⌘ and a letter bring an app, the
/// same again hide it or go to the next of that letter, and the key held by
/// itself shows which letters there are.
@MainActor
final class AppKeysService: ObservableObject {
    static let shared = AppKeysService()

    /// The key does something else already.
    @Published private(set) var isTaken = false
    @Published private(set) var table: [Character: [String]] = [:]

    private var tap: AppKeysTap?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var recent: [String] = []
    private let list = AppKeysList()

    func apply() {
        guard AppKeysSettings.isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { stop(); return }
        let usage: UInt32 = AppKeysSettings.modifier == .rightCommand ? 0xE7 : 0xE6
        isTaken = Self.isTaken(usage)
        observe()
        refresh()
        guard !isTaken else { closeTap(); return }
        if tap?.isValid == false { closeTap() }
        if let tap { tap.follow(AppKeysSettings.modifier); return }
        let next = AppKeysTap(AppKeysSettings.modifier, press: { code in
            DispatchQueue.main.async { MainActor.assumeIsolated { AppKeysService.shared.pressed(code) } }
        }, list: { shows in
            DispatchQueue.main.async { MainActor.assumeIsolated { AppKeysService.shared.showList(shows) } }
        })
        if next.open() { tap = next; tap?.codes.value = codes } else {
            GestureLog.shared.log("Opening apps with a letter needs Accessibility", level: .error)
        }
    }

    static func isTaken(_ usage: UInt32) -> Bool {
        (InputRemapSettings.hyperEnabled && InputRemapSettings.hyperSource == usage)
            || (QuickInputSwitchSettings.isOn && QuickInputSwitchSettings.source == usage)
            || InputRemapSettings.remaps.contains { $0.from == usage && $0.to != usage }
    }

    private func stop() {
        closeTap()
        observers.forEach { $0.removeObserver($1) }
        observers = []
        list.hide()
        isTaken = false
    }

    private func closeTap() {
        tap?.close()
        tap = nil
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (AppKeysService, NSRunningApplication?) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { if let self { act(self, app) } }
            }))
        }
        on(workspace, NSWorkspace.didLaunchApplicationNotification) { service, _ in service.refresh() }
        on(workspace, NSWorkspace.didTerminateApplicationNotification) { service, _ in service.refresh() }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { service, app in
            guard let id = app?.bundleIdentifier else { return }
            service.recent.removeAll { $0 == id }
            service.recent.insert(id, at: 0)
        }
        on(workspace, NSWorkspace.didWakeNotification) { service, _ in service.tap?.enableIfOff() }
        on(.default, PermissionWatchdog.accessibilityLost) { service, _ in service.closeTap() }
        on(.default, PermissionWatchdog.accessibilityRecovered) { service, _ in service.apply() }
    }

    // MARK: Letters

    private var codes: Set<UInt16> { Set(table.keys.compactMap { AppKeys.codes[$0] }) }

    private func refresh() {
        // `refresh` runs as an app says it quits, while it is still listed.
        let running = AppKeysSettings.byName ? NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated } : []
        let apps = running.compactMap { app -> AppKeys.App? in
            guard let id = app.bundleIdentifier, !AOMApp.isOwn(id) else { return nil }
            let written = app.bundleURL?.deletingPathExtension().lastPathComponent
            return .init(bundleID: id, names: [app.localizedName, written].compactMap { $0 })
        }
        let next = AppKeys.table(running: apps, fixed: AppKeysSettings.fixed, byName: AppKeysSettings.byName)
        if next != table { table = next }
        tap?.codes.value = codes
    }

    private func pressed(_ code: UInt16) {
        list.hide()
        guard let letter = AppKeys.letters[code], let apps = table[letter],
              let step = AppKeys.step(apps, front: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, recent: recent) else { return }
        switch step {
        case .hide(let id): NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.hide()
        case .open(let id):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                GestureHUD.shared.show(title: "\(AOMAppDisplayName.name(id)) isn't installed", detail: "Its letter is in Settings › Typing & Input", icon: "questionmark.app")
                return
            }
            // Opened, not only activated: one without a window gets one, as from the Dock.
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func showList(_ shows: Bool) { shows ? list.show(rows(), modifier: AppKeysSettings.modifier) : list.hide() }

    private func rows() -> [AppKeysList.Row] {
        table.keys.sorted().map { letter in
            .init(letter: String(letter), apps: (table[letter] ?? []).map { id in
                .init(name: AOMAppDisplayName.name(id), icon: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { AOMIconCache.file($0.path) })
            })
        }
    }

    // MARK: Preview

    func showPreviewSample() {
        guard PresetManager.isUIPreview else { return }
        let samples = [("A", ["App Store"]), ("C", ["Calendar", "Chess"]), ("F", ["Finder"]), ("M", ["Mail", "Maps", "Music"]),
                       ("N", ["Notes"]), ("S", ["Safari"]), ("T", ["TextEdit", "Terminal"]), ("Z", ["KakaoTalk"])]
        list.show(samples.map { letter, names in
            .init(letter: letter, apps: names.map { name in
                let path = ["/System/Applications/\(name).app", "/Applications/\(name).app", "/System/Applications/Utilities/\(name).app",
                            "/System/Library/CoreServices/\(name).app"].first(where: FileManager.default.fileExists)
                return .init(name: name, icon: path.map { AOMIconCache.file($0) })
            })
        }, modifier: .rightCommand)
    }
}

/// The tap: on the input thread, before every app's.
final class AppKeysTap {
    /// The letters that have an app.
    let codes = AOMLocked<Set<UInt16>>([])
    private var hold = AppKeysHold()
    private var modifier: AppKeysModifier
    private var isListed = false
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private let press: (UInt16) -> Void
    private let list: (Bool) -> Void

    /// Held this long by itself, it shows the letters.
    static let listAfter: TimeInterval = 0.6

    // Test seam.
    var later: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { AOMInputThread.shared.perform(work) }
    }

    init(_ modifier: AppKeysModifier, press: @escaping (UInt16) -> Void, list: @escaping (Bool) -> Void) {
        self.modifier = modifier
        self.press = press
        self.list = list
    }

    // MARK: From the main thread

    var isValid: Bool { port.map { CFMachPortIsValid($0) } ?? false }

    func open() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | CGEventMask(1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<AppKeysTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return false }
        self.port = port
        self.source = source
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    /// A key may be on its way through, so the tap stays until its thread is past it.
    func close() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            withExtendedLifetime(self) {
                if isListed { list(false) }
                CFMachPortInvalidate(port)
                AOMInputThread.shared.remove(source)
            }
        }
    }

    func follow(_ modifier: AppKeysModifier) { AOMInputThread.shared.perform { [self] in self.modifier = modifier } }

    func enableIfOff() {
        guard let port, !CGEvent.tapIsEnabled(tap: port) else { return }
        CGEvent.tapEnable(tap: port, enable: true)
    }

    // MARK: On the input thread

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            hold = AppKeysHold()
            show(false)
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return .passUnretained(event) }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)), flags = event.flags.rawValue
        let answer: AppKeysHold.Answer
        switch type {
        case .flagsChanged:
            guard hold.modifiers(flags, modifier) else { return .passUnretained(event) }
            if hold.isHeld { wait() } else { show(false) }
            return .passUnretained(event)
        case .keyDown:
            answer = hold.down(code, flags: flags, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, modifier, codes: codes.value)
            show(false)
        case .keyUp: answer = hold.up(code)
        default: return .passUnretained(event)
        }
        switch answer {
        case .pass: return .passUnretained(event)
        case .swallow: return nil
        case .press(let code): press(code); return nil
        }
    }

    private func wait() {
        let serial = hold.serial
        later(Self.listAfter) { [weak self] in
            guard let self, self.hold.isHeld, self.hold.serial == serial, !self.codes.value.isEmpty else { return }
            self.show(true)
        }
    }

    private func show(_ shows: Bool) {
        guard shows != isListed else { return }
        isListed = shows
        list(shows)
    }
}
