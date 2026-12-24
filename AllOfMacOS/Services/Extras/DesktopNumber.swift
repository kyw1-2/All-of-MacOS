import AOMCore
import AppKit

/// 9.4 (A6): which desktop shows, beside AOM's icon: "2 · Mail", or the app
/// that is in full screen. macOS tells of every change; nothing is asked in
/// between. With two displays it is the one the pointer is on.
@MainActor
final class DesktopNumber: AOMExtraService {
    static let shared = DesktopNumber()
    /// Goes at once, without the slide, with a very quick swipe that no hand made.
    static let instantKey = "AOMDesktopNumber.instant"

    private(set) var text: String?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, observers.isEmpty else { return }
        func on(_ center: NotificationCenter, _ name: Notification.Name) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DesktopNumber.shared.look() }
            }))
        }
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        // The pointer went over to the other display and something was clicked there.
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        on(.default, NSApplication.didChangeScreenParametersNotification)
        look()
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        text = nil
        AOMMenuBarStatus.changed()
    }

    private func look() {
        let all = AOMDesktops.now() ?? []
        let now = AOMDesktops.current(all, on: AOMDesktops.identifier(of: .underPointer)).map { Self.words($0, names: AOMDesktopNames.all(desktops: all)) }
        guard now != text else { return }
        text = now
        AOMMenuBarStatus.changed()
    }

    /// A name was given.
    func renamed() { if !observers.isEmpty { look() } }

    /// Pure: "2", "2 · Mail", "Keynote".
    static func words(_ desktop: AOMDesktop, names: [Int: String]) -> String {
        guard let number = desktop.number else { return MenuBarTokenLine.cut(app(of: desktop), to: 14) }
        return names[number].map { "\(number) · \(MenuBarTokenLine.cut($0, to: 12))" } ?? "\(number)"
    }

    static func app(of desktop: AOMDesktop) -> String {
        desktop.app ?? desktop.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "Full Screen"
    }

    // MARK: Going to another

    /// The desktops, for the menu of AOM's icon; nil while the number is off.
    static func menuItem() -> NSMenuItem? {
        guard AOMExtras.isOn(.desktopNumber), let all = AOMDesktops.now(), all.count > 1 else { return nil }
        let names = AOMDesktopNames.all(desktops: all)
        let shown = AOMDesktops.current(all, on: AOMDesktops.identifier(of: .underPointer))
        let item = NSMenuItem(title: "Desktops", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: AOMExtra.desktopNumber.symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: "Desktops")
        for desktop in all {
            let title = desktop.number.map { number in names[number].map { "Desktop \(number) · \($0)" } ?? "Desktop \(number)" } ?? app(of: desktop)
            let row = SystemToolMenuItem(title: title) { MainActor.assumeIsolated { DesktopNumber.go(to: desktop) } }
            row.state = desktop == shown ? .on : .off
            // macOS has a shortcut for the first nine.
            row.isEnabled = desktop.number.map { $0 <= 9 || DesktopSwipe.isOn } ?? true
            menu.addItem(row)
        }
        item.submenu = menu
        return item
    }

    static func go(to desktop: AOMDesktop) {
        guard let number = desktop.number else {
            _ = desktop.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.activate() }
            return
        }
        guard number <= 9 else { DesktopSwipe.go(to: number) { _ in }; return }
        var action = TriggerAction(actionType: .switchToDesktop)
        action.parameters.desktopNumber = number
        ActionExecutor.executeAction(action)
    }
}

/// An experiment, off at first: to another desktop without the slide. Between
/// desktops macOS follows a swipe of the trackpad, and one that is over as it
/// begins, at a great speed, leaves nothing to draw. The numbers of the event's
/// fields are macOS's own and may change; so it is looked at whether the right
/// desktop shows, and macOS's shortcut goes there if it doesn't.
enum DesktopSwipe {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: DesktopNumber.instantKey) }

    /// Pure: how many desktops to the right (left below 0) on the display that
    /// has it; nil when it is there already or on a display the pointer isn't on.
    static func steps(to number: Int, in all: [AOMDesktop], display: String?) -> Int? {
        guard let shown = AOMDesktops.current(all, on: display) else { return nil }
        let row = all.filter { $0.display == shown.display }
        guard let from = row.firstIndex(of: shown), let to = row.firstIndex(where: { $0.number == number }), from != to else { return nil }
        return to - from
    }

    /// `done(false)`: it didn't get there.
    static func go(to number: Int, _ done: @escaping (Bool) -> Void) {
        let display = AOMDesktops.identifier(of: .underPointer)
        guard let all = AOMDesktops.now(), let steps = steps(to: number, in: all, display: display), CGPreflightPostEventAccess() else { done(false); return }
        for _ in 0..<abs(steps) { swipe(right: steps > 0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            done(AOMDesktops.now().flatMap { AOMDesktops.current($0, on: display) }?.number == number)
        }
    }

    private enum Field {
        static let type = CGEventField(rawValue: 55)!, kind = CGEventField(rawValue: 110)!, axis = CGEventField(rawValue: 123)!
        static let progress = CGEventField(rawValue: 124)!, speed = CGEventField(rawValue: 129)!
        static let phase = CGEventField(rawValue: 132)!, side = CGEventField(rawValue: 135)!
    }

    private static func swipe(right: Bool) {
        for phase in [Int64(1), 4] {
            // The gesture and the Dock's part of it come as a pair.
            guard let gesture = CGEvent(source: nil), let dock = CGEvent(source: nil) else { return }
            gesture.setIntegerValueField(Field.type, value: 29)
            dock.setIntegerValueField(Field.type, value: 30)
            dock.setIntegerValueField(Field.kind, value: 23)
            dock.setIntegerValueField(Field.phase, value: phase)
            dock.setIntegerValueField(Field.side, value: right ? 1 : 0)
            dock.setIntegerValueField(Field.axis, value: 1)
            if phase == 4 {
                dock.setDoubleValueField(Field.progress, value: right ? 2 : -2)
                dock.setDoubleValueField(Field.speed, value: right ? 400 : -400)
            }
            for event in [dock, gesture] {
                event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
                event.post(tap: .cgSessionEventTap)
            }
        }
    }
}
