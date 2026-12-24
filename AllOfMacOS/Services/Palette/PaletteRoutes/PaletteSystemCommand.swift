import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

/// Raycast's System Commands (manual.raycast.com/system-commands) that AOM
/// already performs as actions, plus Restart and Shut Down through macOS's
/// own dialogs. Each runs on the app that was in front.
struct PaletteSystemCommand: Identifiable {
    enum Kind: Equatable {
        case action(ActionType)
        /// loginwindow's "show restart / shut down dialog" events: macOS asks.
        case restartDialog, shutDownDialog
        /// 7.4: Desktop N — ↩ goes there, ⌘↩ carries the front window, Rename….
        case desktop(Int)
    }

    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let group: String
    let kind: Kind
    var aliases: [String] = []
    /// Asked in the panel first (the action's own alert is then skipped).
    var confirmation: (title: String, message: String, button: String)?

    /// The fixed commands, then Desktop 1–9 with their AOM names.
    static var all: [PaletteSystemCommand] { fixed + desktops }

    static var desktops: [PaletteSystemCommand] {
        let names = AOMDesktopNames.all()
        return (1...9).map { number in
            let name = names[number]
            return .init(id: "system.desktop.\(number)", title: name.map { "Desktop \(number) · \($0)" } ?? "Desktop \(number)",
                         subtitle: "↩ Go · ⌘↩ Move the front window here · 데스크탑 \(number)", symbol: "\(number).square",
                         group: "Desktops", kind: .desktop(number),
                         aliases: ["desktop \(number)", "데스크탑 \(number)", "데스크톱 \(number)", "space \(number)"] + (name.map { [$0] } ?? []))
        }
    }

    static let fixed: [PaletteSystemCommand] = [
        .init(id: "system.lock", title: "Lock Screen", subtitle: "Lock the Mac · 화면 잠금", symbol: "lock",
              group: "Power & session", kind: .action(.lockScreen), aliases: ["lock", "잠금", "화면 잠금"]),
        .init(id: "system.sleep", title: "Sleep", subtitle: "Put the Mac to sleep · 잠자기", symbol: "moon",
              group: "Power & session", kind: .action(.sleepComputer), aliases: ["sleep", "잠자기", "절전"]),
        .init(id: "system.sleepDisplays", title: "Sleep Displays", subtitle: "Turn the displays off · 화면 끄기",
              symbol: "display", group: "Power & session", kind: .action(.sleepDisplay), aliases: ["화면 끄기", "display off"]),
        .init(id: "system.screenSaver", title: "Start Screen Saver", subtitle: "화면 보호기", symbol: "tv",
              group: "Power & session", kind: .action(.startScreenSaver), aliases: ["screen saver", "화면 보호기"]),
        .init(id: "system.restart", title: "Restart…", subtitle: "macOS asks before anything quits · 재시동",
              symbol: "arrow.clockwise.circle", group: "Power & session", kind: .restartDialog,
              aliases: ["restart", "reboot", "재시동", "재부팅", "다시 시작"]),
        .init(id: "system.shutDown", title: "Shut Down…", subtitle: "macOS asks before anything quits · 시스템 종료",
              symbol: "power", group: "Power & session", kind: .shutDownDialog,
              aliases: ["shut down", "shutdown", "power off", "시스템 종료", "전원 끄기"]),
        .init(id: "system.logOut", title: "Log Out…", subtitle: "Apps are asked to quit · 로그아웃", symbol: "rectangle.portrait.and.arrow.right",
              group: "Power & session", kind: .action(.logOut), aliases: ["log out", "logout", "로그아웃"],
              confirmation: ("Log Out Now?", "Apps are asked to quit, then you are logged out.", "Log Out")),
        .init(id: "system.emptyTrash", title: "Empty Trash…", subtitle: "Delete everything in the Trash · 휴지통 비우기",
              symbol: "trash.slash", group: "Files", kind: .action(.emptyTrash), aliases: ["empty trash", "휴지통 비우기", "휴지통"],
              confirmation: ("Empty the Trash?", "Everything in the Trash is deleted for good. This can't be undone.", "Empty Trash")),
        .init(id: "system.eject", title: "Eject All Disks", subtitle: "External and disk images · 디스크 추출", symbol: "eject",
              group: "Files", kind: .action(.ejectAllDisks), aliases: ["eject", "추출", "디스크 꺼내기"]),
        .init(id: "system.hiddenFiles", title: "Toggle Hidden Files", subtitle: "Show or hide them in Finder · 숨김 파일",
              symbol: "eye", group: "Files", kind: .action(.toggleHiddenFiles), aliases: ["hidden files", "숨김 파일"]),
        .init(id: "system.appearance", title: "Toggle System Appearance", subtitle: "Light or dark mode · 다크 모드",
              symbol: "circle.lefthalf.filled", group: "Appearance", kind: .action(.toggleDarkMode),
              aliases: ["dark mode", "light mode", "appearance", "다크 모드", "라이트 모드", "다크모드"]),
        // 7.24.1 (Codex audit §3.2): no Toggle Do Not Disturb here — it needs
        // a Shortcut set up first, so like the action browser it lives only
        // in automations, where its form says how.
        .init(id: "system.showDesktop", title: "Show Desktop", subtitle: "Move every window aside · 데스크탑 보기",
              symbol: "menubar.dock.rectangle", group: "Apps & windows", kind: .action(.showDesktop),
              aliases: ["desktop", "데스크탑", "바탕화면"]),
        .init(id: "system.hideOthers", title: "Hide All Apps Except Frontmost", subtitle: "다른 앱 가리기",
              symbol: "eye.slash", group: "Apps & windows", kind: .action(.hideOtherApps),
              aliases: ["hide others", "hide all", "다른 앱 가리기", "가리기"]),
        .init(id: "system.missionControl", title: "Mission Control", subtitle: "Every window and Space · 미션 컨트롤",
              symbol: "rectangle.3.group", group: "Apps & windows", kind: .action(.missionControl), aliases: ["미션 컨트롤"]),
        .init(id: "system.dismissNotifications", title: "Dismiss All Notifications", subtitle: "Close every banner and alert · 알림 모두 닫기",
              symbol: "bell.slash", group: "Apps & windows", kind: .action(.dismissNotifications),
              aliases: ["dismiss notifications", "clear notifications", "알림 닫기", "알림 지우기", "알림 모두 닫기"]),
        .init(id: "system.notificationCenter", title: "Open Notification Center", subtitle: "알림 센터", symbol: "bell",
              group: "Apps & windows", kind: .action(.openNotificationCenter), aliases: ["notifications", "알림"]),
        .init(id: "system.controlCenter", title: "Open Control Center", subtitle: "제어 센터", symbol: "switch.2",
              group: "Apps & windows", kind: .action(.openControlCenter), aliases: ["control center", "제어 센터"]),
        .init(id: "system.wifi", title: "Toggle Wi-Fi", subtitle: "와이파이 켜기/끄기", symbol: "wifi",
              group: "Network", kind: .action(.setWiFiPower), aliases: ["wifi", "wi-fi", "와이파이"]),
        .init(id: "system.bluetooth", title: "Toggle Bluetooth", subtitle: "Bluetooth keyboards and mice disconnect · 블루투스",
              symbol: "dot.radiowaves.left.and.right", group: "Network", kind: .action(.setBluetoothPower),
              aliases: ["bluetooth", "블루투스"]),
        .init(id: "system.airplane", title: "Toggle Airplane Mode", subtitle: "Wi-Fi and Bluetooth off, then back as they were · 비행기 모드",
              symbol: "airplane", group: "Network", kind: .action(.setAirplaneMode),
              aliases: ["airplane", "flight mode", "비행기 모드", "비행 모드"]),
        .init(id: "system.mute", title: "Toggle Mute", subtitle: "The sound output · 음소거", symbol: "speaker.slash",
              group: "Sound", kind: .action(.muteVolume), aliases: ["mute", "음소거", "소리 끄기"]),
        .init(id: "system.micMute", title: "Toggle Microphone Mute", subtitle: "The default microphone · 마이크 음소거",
              symbol: "mic.slash", group: "Sound", kind: .action(.toggleMuteMicrophone),
              aliases: ["mic", "microphone", "마이크", "마이크 끄기"]),
    ]

    /// The macOS dialog events loginwindow answers (kAEShowRestartDialog,
    /// kAEShowShutdownDialog): nothing quits until the user confirms there.
    var appleEventSource: String? {
        switch kind {
        case .restartDialog: return "tell application \"loginwindow\" to «event aevtrrst»"
        case .shutDownDialog: return "tell application \"loginwindow\" to «event aevtrsdn»"
        case .action, .desktop: return nil
        }
    }

    @MainActor
    func run() {
        switch kind {
        case .action(let type):
            var action = TriggerAction(actionType: type)
            // The launcher already asked (or the command needs no question).
            if confirmation != nil { action.parameters.requiresConfirmation = false }
            ActionExecutor.executeAction(action)
        case .restartDialog, .shutDownDialog:
            guard let source = appleEventSource else { return }
            AppleEventScripts.run(source, action: title, timeout: 15) { _ in }
        case .desktop(let number):
            var action = TriggerAction(actionType: .switchToDesktop)
            action.parameters.desktopNumber = number
            ActionExecutor.executeAction(action)
        }
    }

    /// Desktop N's ⌘↩: the window that was in front goes to it.
    @MainActor
    func moveFrontWindowHere() {
        guard case .desktop(let number) = kind else { return }
        var action = TriggerAction(actionType: .moveWindowToDesktop)
        action.parameters.desktopNumber = number
        ActionExecutor.executeAction(action)
    }

    /// Desktop N's Rename…: AOM's own name for it (macOS has none).
    @MainActor
    func rename() {
        guard case .desktop(let number) = kind else { return }
        AskForInput.ask(prompt: "Name for Desktop \(number) (empty clears it)", initial: AOMDesktopNames.name(number) ?? "") { value in
            guard let value else { return }
            AOMDesktopNames.setName(value, for: number)
            DesktopNumber.shared.renamed()
        }
    }
}
