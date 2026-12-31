import AOMCore
import AppKit
import CoreGraphics

/// 9.4 (D1): with a monitor connected and the lid open, only the monitor shows a
/// picture. The built-in screen repeats the monitor, so no window can be on it,
/// and its light is turned down to nothing.
///
/// The ways back come first. The light returns when no monitor is left, before
/// the Mac sleeps, when AOM quits, when the lid is closed and opened, and when ⌘
/// is pressed eight times. macOS itself ends the repeating with AOM's process,
/// and a small guard process sees to the light if AOM is killed.
@MainActor
final class BuiltInDisplayOff: AOMExtraService, ObservableObject {
    static let shared = BuiltInDisplayOff()
    /// The brightness to go back to, while the screen is dark.
    static let owedKey = "AOMBuiltInDisplay.owed"
    /// Not in the settings: ends the screen's connection instead of its light. It
    /// has to pass the tries on a real Mac first (unplugging, sleeping, a monitor
    /// that is switched off, AOM killed) that the spec lists.
    static let disconnectsKey = "AOMBuiltInDisplay.disconnects"

    // MARK: What to do, without a screen

    struct Facts: Equatable {
        /// The lid is open and the screen is known to macOS.
        var hasBuiltIn = false
        /// Real monitors: not AirPlay, Sidecar or another screen of software.
        var monitors = 0
        var isAsleep = false
        /// The lid was opened again: the person wants to see the screen.
        var isPaused = false
    }

    enum Step: Equatable { case nothing, darken, light }

    /// Pure.
    nonisolated static func step(_ facts: Facts, isDark: Bool) -> Step {
        let wanted = facts.hasBuiltIn && facts.monitors > 0 && !facts.isAsleep && !facts.isPaused
        return wanted == isDark ? .nothing : wanted ? .darken : .light
    }

    /// ⌘ and nothing else, this many times, each soon after the one before. Pure.
    struct Taps: Equatable {
        static let enough = 8
        static let gap: TimeInterval = 0.6
        private var count = 0
        private var last: TimeInterval = -1

        /// `isDown`: ⌘ went down, with no other modifier. True with the last one.
        mutating func pressed(isDown: Bool, alone: Bool, at time: TimeInterval) -> Bool {
            guard alone else { count = 0; return false }
            guard isDown else { return false }
            count = time - last <= Self.gap ? count + 1 : 1
            last = time
            guard count >= Self.enough else { return false }
            count = 0
            return true
        }
    }

    // MARK: Running

    @Published private(set) var isDark = false
    private var wake = WakeDelay()

    struct WakeDelay {
        private(set) var isAsleep = false
        private var pending: UUID?

        mutating func sleep() {
            isAsleep = true
            pending = nil
        }

        mutating func begin() -> UUID {
            let ticket = UUID()
            pending = ticket
            return ticket
        }

        mutating func finish(_ ticket: UUID) -> Bool {
            guard pending == ticket else { return false }
            self = WakeDelay()
            return true
        }
    }
    private var isPaused = false
    private var hadBuiltIn = false
    private var monitors = Set<String>()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let keys = EventMonitorBag()
    private var taps = Taps()
    private var news: BrightnessNews?
    private var pending: [DispatchWorkItem] = []
    private var sentinel: Process?
    private var isAsked = false

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { work() } }))
        }
        // At once and again: a cable that is pulled out is noticed in steps.
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.look(after: [0, 0.6, 1.8]) }
        on(workspace, NSWorkspace.willSleepNotification) { [weak self] in
            self?.wake.sleep()
            self?.light()
        }
        on(workspace, NSWorkspace.didWakeNotification) { [weak self] in
            // The monitor has to be back, and to stay.
            guard let ticket = self?.wake.begin() else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                MainActor.assumeIsolated {
                    guard self?.wake.finish(ticket) == true else { return }
                    self?.look()
                }
            }
        }
        let press: (NSEvent) -> Void = { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift]), time = event.timestamp
            MainActor.assumeIsolated {
                guard let self, self.taps.pressed(isDown: flags.contains(.command), alone: flags.subtracting(.command).isEmpty, at: time) else { return }
                self.light()
                AOMExtras.shared.set(.builtInDisplay, on: false)
            }
        }
        keys.addGlobal(.flagsChanged, handler: press)
        keys.addLocal(.flagsChanged) { press($0); return $0 }
        isPaused = false
        hadBuiltIn = Self.builtIn() != nil
        look()
        // Chosen just now, not at launch: it waits to be kept.
        if isDark, isAsked {
            AOMKeepOrRevert.shared.ask("Keep the Built-in Display Off?", owner: "builtInDisplay", symbol: "laptopcomputer.slash",
                                       line: { "It comes back in \($0) s. Later: press ⌘ eight times, or close and open the lid." }) {
                AOMExtras.shared.set(.builtInDisplay, on: false)
            }
        }
        isAsked = false
    }

    /// The switch was pressed: ask whether to keep it.
    func chosen() { isAsked = true }

    func stop() {
        wake = WakeDelay()
        pending.forEach { $0.cancel() }
        pending = []
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        keys.removeAll()
        light()
    }

    private func look(after delays: [TimeInterval]) {
        pending.forEach { $0.cancel() }
        pending = delays.map { delay in
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.look() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private func look() {
        let builtIn = Self.builtIn(), now = Set(Self.monitors())
        // Disconnected, it isn't in the list although the lid is open.
        let present = builtIn != nil || (isDark && disconnected != nil)
        if present, !hadBuiltIn { isPaused = true }
        // A monitor that comes along begins anew.
        if !now.subtracting(monitors).isEmpty, hadBuiltIn { isPaused = false }
        hadBuiltIn = present
        monitors = now
        switch Self.step(Facts(hasBuiltIn: present, monitors: now.count, isAsleep: wake.isAsleep, isPaused: isPaused), isDark: isDark) {
        // 9.6.2: a screen that came back to macOS after its light was owed.
        case .nothing: if !isDark, isOwed, builtIn != nil { giveLightBack() }
        case .darken: darken()
        case .light: light()
        }
    }

    private var disconnected: CGDirectDisplayID?

    private func darken() {
        guard let builtIn = Self.builtIn(), let monitor = Self.monitorIDs().first else { return }
        // Dark still from the last time: that is not the brightness to go back to.
        let read = DisplayControlService.brightness(builtIn) ?? 0.5
        let before = read < 0.02 ? Float(UserDefaults.standard.object(forKey: Self.owedKey) as? Double ?? Double(read)) : read
        // Noted first, so that a crash in the next line is put right too.
        UserDefaults.standard.set(Double(max(before, 0.2)), forKey: Self.owedKey)
        startSentinel(builtIn, brightness: max(before, 0.2))
        if UserDefaults.standard.bool(forKey: Self.disconnectsKey), Self.setConnected(builtIn, false) {
            disconnected = builtIn
            isDark = true
            return
        }
        guard DisplayControlService.configureDisplays(.forAppOnly, { CGConfigureDisplayMirrorOfDisplay($0, builtIn, monitor) == .success }) else {
            settle()
            AOMExtraNotice.warn("The Built-in Display Stays On", "macOS didn’t let it repeat the monitor.", key: "builtInDisplay")
            AOMExtras.shared.set(.builtInDisplay, on: false)
            return
        }
        isDark = true
        _ = DisplayControlService.setBrightness(builtIn, 0)
        // Light from the room, or a brightness key, would turn it up again.
        news = BrightnessNews(of: builtIn) { [weak self] in
            guard let self, self.isDark, let level = DisplayControlService.brightness(builtIn), level > 0.001 else { return }
            _ = DisplayControlService.setBrightness(builtIn, 0)
        }
    }

    /// Never fails quietly: each part is done whatever came of the one before.
    private func light() {
        news?.end()
        news = nil
        guard isDark || UserDefaults.standard.object(forKey: Self.owedKey) != nil else { return }
        if let id = disconnected {
            _ = Self.setConnected(id, true)
            disconnected = nil
        }
        if isDark { CGRestorePermanentDisplayConfiguration() }
        isDark = false
        giveLightBack()
    }

    private func settle() {
        sentinel?.terminate()
        sentinel = nil
        UserDefaults.standard.removeObject(forKey: Self.owedKey)
    }

    // MARK: The light

    private var isOwed: Bool { UserDefaults.standard.object(forKey: Self.owedKey) != nil }
    private var tries: [DispatchWorkItem] = []

    /// 9.6.2: the guard stands and the brightness stays noted until the screen is
    /// seen with light. Both went with the first try, and after a screen that
    /// didn't take it nothing knew any more that it was dark.
    private func giveLightBack() {
        tries.forEach { $0.cancel() }
        tries = []
        guard !giveLight(isLast: false) else { return }
        // While macOS still rearranges the screens it may not take it.
        let delays = [0.5, 1.5, 4, 10]
        tries = delays.map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.isDark, self.isOwed else { return }
                    _ = self.giveLight(isLast: delay == delays.last)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    /// True when the light is on again and nothing is owed.
    private func giveLight(isLast: Bool) -> Bool {
        guard let id = Self.builtIn() else { return false }
        let level = Float(UserDefaults.standard.object(forKey: Self.owedKey) as? Double ?? 0.5)
        let taken = DisplayControlService.setBrightness(id, level)
        guard Self.isLit(DisplayControlService.brightness(id), taken: taken, isLast: isLast) else { return false }
        settle()
        return true
    }

    /// Pure: a screen that doesn't tell its brightness counts at the last try,
    /// if it took the value.
    nonisolated static func isLit(_ now: Float?, taken: Bool, isLast: Bool) -> Bool {
        now.map { $0 >= 0.02 } ?? (isLast && taken)
    }

    /// At launch: AOM was killed with the screen dark, and its guard as well.
    static func settleWhatIsOwed() {
        guard UserDefaults.standard.object(forKey: owedKey) != nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        shared.giveLightBack()
    }

    // MARK: The guard

    static let guardFlag = "--aom-give-back-display"

    private func startSentinel(_ display: CGDirectDisplayID, brightness: Float) {
        guard sentinel?.isRunning != true, let program = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = program
        process.arguments = [Self.guardFlag, "\(ProcessInfo.processInfo.processIdentifier)", "\(display)", "\(brightness)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run(); sentinel = process } catch { sentinel = nil }
    }

    /// In the guard process, before anything of AOM starts: waits for AOM to end,
    /// turns the light on, and ends. Ended itself first when all is well.
    nonisolated static func standGuard(_ arguments: [String]) -> Never {
        guard arguments.count == 3, let pid = pid_t(arguments[0]), pid > 1, let display = UInt32(arguments[1]), let level = Float(arguments[2]),
              (0.05...1).contains(level) else { exit(2) }
        let queue = kqueue()
        var wanted = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: NOTE_EXIT, data: 0, udata: nil)
        // It is gone already: then this is the time.
        if queue >= 0, kevent(queue, &wanted, 1, nil, 0, nil) == 0, kill(pid, 0) == 0 {
            var happened = kevent()
            while kevent(queue, nil, 0, &happened, 1, nil) < 0, errno == EINTR {}
        }
        _ = setConnected(display, true)
        for _ in 0..<4 {
            _ = DisplayControlService.setBrightness(display, level)
            usleep(700_000)
        }
        exit(0)
    }

    // MARK: Screens

    private static func online() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func builtIn() -> CGDirectDisplayID? { online().first { CGDisplayIsBuiltin($0) != 0 } }
    static func monitorIDs() -> [CGDirectDisplayID] { online().filter { CGDisplayIsBuiltin($0) == 0 && !isSoftware($0) } }
    private static func monitors() -> [String] { monitorIDs().map { DisplayControlService.displayUUID($0) ?? "\($0)" } }

    private typealias Info = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    private static let info: Info? = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_NOW)
        .flatMap { dlsym($0, "CoreDisplay_DisplayCreateInfoDictionary") }.map { unsafeBitCast($0, to: Info.self) }

    /// AirPlay, Sidecar, DisplayLink and other screens made by software: they can
    /// go with their app, without a cable that is pulled out.
    static func isSoftware(_ id: CGDirectDisplayID) -> Bool {
        guard let info else { return false }
        // One that macOS tells nothing of could be any: the screen stays on.
        guard let facts = info(id)?.takeRetainedValue() as? [String: Any] else { return true }
        return facts["kCGDisplayIsVirtualDevice"] as? Bool ?? false || facts["kCGDisplayIsAirPlay"] as? Bool ?? false
    }

    private typealias Enable = @convention(c) (CGDisplayConfigRef, UInt32, Bool) -> Int32

    /// Ends or restores a screen's connection. False where macOS hasn't the function.
    private nonisolated static func setConnected(_ id: CGDirectDisplayID, _ connected: Bool) -> Bool {
        guard let enable = AOMSpaces.function("CGSConfigureDisplayEnabled", as: Enable.self) else { return false }
        return DisplayControlService.configureDisplays(.forAppOnly) { enable($0, id, connected) == 0 }
    }
}

private enum AOMSpaces {
    static func function<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}
