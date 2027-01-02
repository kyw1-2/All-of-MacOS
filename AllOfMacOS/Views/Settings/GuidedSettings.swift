import AOMCore
import SwiftUI

extension SettingsCategory {
    var purpose: String {
        switch self {
        case .changed: "Everything you set, each with a way back"
        case .general: "Choose how AOM starts and gives feedback"
        case .appearance: "Set the theme, glass and highlight color"
        case .contexts: "See what turns Class, Build and Everyday on"
        case .modules: "Turn tools on or off and open their settings"
        case .menuBar: "Arrange icons, quick actions and readings"
        case .windows: "Snap windows and set trackpad gestures"
        case .input: "Switch languages and dictate text"
        case .capture: "Set up screenshots and recordings"
        case .clipboard: "Control what stays in your history"
        case .automation: "Set up triggers, keys and mouse controls"
        case .ai: "Ask AI, view agent usage and manage accounts"
        case .shortcuts: "Record keyboard shortcuts"
        case .permissions: "Check which features need access"
        case .data: "Manage backups and restore preferences"
        case .about: "Check the version and release notes"
        }
    }
}

extension SettingsSearch {
    static let suggestions = [
        "Show CPU and RAM", "Hide icons", "Launch at login", "Save screenshots",
        "Clipboard history", "Keyboard shortcuts", "Manage Codex accounts", "Backups", "Permissions"
    ]

    /// Phrases people use before they know the names in the sidebar.
    static let aliases: [String: String] = [
        "launchAtLogin": "open automatically when I log in startup start with my mac 자동 실행 시작 프로그램",
        "appearance": "change dark light mode 다크 모드 밝게 어둡게",
        "modules": "enable disable turn features tools on off 기능 켜기 끄기",
        "captureDetail": "where to save screenshots folder location 스크린샷 캡처 저장 위치 폴더",
        "clipboardStorage": "how long to keep clipboard history copied items exclude apps 클립보드 기록 보관 기간 제외 앱",
        "shortcutRecorder": "change keyboard shortcuts keys 변경 단축키 설정",
        "permissions": "grant allow access screen recording input monitoring 화면 기록 녹화 입력 모니터링 권한 허용",
        "backups": "move to a new mac export import settings advanced backup restore data 설정 내보내기 가져오기 이전",
        "ai-provider-import": "import from shell environment api key keychain dotenv provider key 가져오기 환경변수 셸 키체인",
        "agentLimitsNow": "manage accounts codex account switch change active current saved add rename remove claude account profiles agent usage accounts 코덱스 계정 변경 전환 추가 관리 메인계정 메인 계정 클로드 계정",
        "agentLimits": "agent usage limits quota tracker usage monitor codex claude usage limits 사용량 한도 모니터링 코덱스 사용량 클로드 사용량",
        "agentLimitsAlerts": "usage alert remaining reset notification 사용량 알림 한도 초기화",
        "tutorial": "first time setup getting started start here 처음 시작 사용법 설정",
        "titleBarSnap": "arrange windows split screen 화면 분할 창 정렬",
        "inputSourcesSwitch": "switch keyboard language per app 앱별 언어 전환"
    ]
}

extension SettingItem {
    func matchesSettingsQuery(_ query: String) -> Bool {
        guard let search = SettingsSearch.Query(query) else { return false }
        return SettingsSearch.IndexedRow(self).rank(search) != nil
    }
}

extension SettingsCatalog {
    static func menuBarItems() -> [SettingItem] {
        let bar = ["menubar", "status bar", "메뉴 막대", "메뉴바", "상단바", "상태바"]
        @MainActor func link(_ id: String, _ route: AOMSetupRoute, _ title: String,
                             _ detail: String, _ action: String, _ terms: String) -> SettingItem {
            let row = AOMSettingRow(title, detail: detail, symbol: route.symbol, showsDivider: false,
                                    onLabelTap: { route.open() }) {
                Button { route.open() } label: {
                    HStack(spacing: AOMSpace.x1) {
                        Text(action)
                        Spacer(minLength: AOMSpace.x1)
                        Image(systemName: "arrow.up.forward").accessibilityHidden(true)
                    }
                    // One width, wide enough for the longest of the four.
                    .frame(minWidth: 124)
                }
                    .accessibilityLabel("\(action) in the main window")
                    .help("Open \(route.destination) in the main window")
            }
            return SettingItem(id: id, category: .menuBar, title: title, subtitle: detail,
                               keywords: bar + [route.keywords, route.goal, route.destination, terms, action],
                               content: AnyView(row), group: "In the Main Window")
        }
        return [
            SettingItem(id: "showMenuBarIcon", category: .menuBar, title: "Show the AOM icon",
                        subtitle: "Menu bar reading and system stats",
                        keywords: bar + [
                            AOMSetupRoute.stats.keywords, AOMSetupRoute.stats.goal,
                            "show hide icon pin live cpu and ram memory load percent network speed",
                            "show in the menu bar on my mac istat menus monitor activity bandwidth internet speed",
                            "메뉴바에 메뉴 막대에 상단바에 아이콘 표시 끄기 고정 실시간 시스템 통계 모니터링",
                            "프로세서 CPU와 CPU 사용률 메모리와 전송량 상시 표시"
                        ], content: AnyView(MenuBarReadings()), group: "AOM Icon and System Stats", stored: SettingKeys.special["showMenuBarIcon"] ?? []),
            link("menuBarLayout", .layout, "Arrange icons",
                 "See which icons overlap the notch or sit off screen", "Arrange Icons",
                 "reorder hidden always hide icons layout move icons notch overflow 아이콘 숨기기 가리기 순서 이동 노치 가림"),
            link("menuBarPanel", .panel, "Customize the panel and menu",
                 "Preview the click panel or edit the right-click menu", "Panel & Menu",
                 "customize panel right click 꾸미기 사용자화 빠른 동작"),
            link("menuBarWeather", .weather, "Weather",
                 "Choose a city, units and what to show", "Set Weather",
                 "celsius fahrenheit 예보 섭씨"),
            link("menuBarHotkeys", .hotkeys, "Menu bar hotkeys",
                 "Open an icon with a keyboard shortcut", "Set Hotkeys",
                 "assign keys 설정 지정"),
            SettingItem(id: "menuBarBackground", category: .menuBar, title: "Menu bar background",
                        subtitle: "A tint and a line behind the macOS menu bar",
                        keywords: bar + ["transparent see through invisible white wallpaper tint color dark strength",
                                         "투명 배경 흰색 하얀 구분 색 진하기 안 보임"],
                        content: AnyView(MenuBarBackdropSettings()), group: "Menu Bar", stored: SettingKeys.special["menuBarBackground"] ?? []),
            SettingItem(id: "panelCalendar", category: .menuBar, title: "Month and world clocks",
                        subtitle: "A month and other cities’ time in the menu bar panel",
                        keywords: bar + ["dato calendar world clock time zone 달력 캘린더 세계 시계"],
                        content: AnyView(PanelCalendarSettingsView()), group: "Menu Bar Panel", stored: SettingKeys.special["panelCalendar"] ?? []),
            SettingItem(id: "sensors", category: .menuBar, title: "Hardware sensors",
                        subtitle: "Menu bar readings and hardware alerts",
                        keywords: bar + ["sensor fan speed cpu temperature adapter input alerts 온도 충전 센서 팬 속도 어댑터 전력"],
                        content: AnyView(SensorSettingsView()), group: "Hardware Sensors", stored: SettingKeys.special["sensors"] ?? [])
        ]
    }
}

/// Keep the visibility switch beside the reading, even in filtered results.
private struct MenuBarReadings: View {
    @AppStorage("showMenuBarIcon") private var visible = true

    var body: some View {
        VStack(spacing: 0) {
            AOMSettingRow("Show the AOM icon",
                          detail: visible ? "Click for the panel or right-click for the menu" : nil,
                          symbol: "menubar.rectangle", showsDivider: false, onLabelTap: { visible.toggle() }) {
                Toggle("Show the AOM icon", isOn: $visible)
            }
            AOMSystemStatsSettings(embedded: true)
        }
        .onChange(of: visible) { _, _ in
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        }
    }
}
