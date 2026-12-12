import Foundation

extension AOMSetupRoute {
    private struct Topic {
        let goal: String
        let destination: String
        let nextStep: String
        let symbol: String
        let keywords: String
    }

    var goal: String { topic.goal }
    var destination: String { topic.destination }
    var nextStep: String { topic.nextStep }
    var symbol: String { topic.symbol }
    var keywords: String {
        let menuTerms = destination.hasPrefix("Menu Bar ›") ? " menubar status bar 메뉴바에 메뉴막대에 상태바에 상단바에" : ""
        return topic.keywords + menuTerms
    }

    private var topic: Topic {
        switch self {
        case .stats:
            return Topic(goal: "Show CPU, memory or network speed in the menu bar",
                         destination: "Menu Bar › System Stats",
                         nextStep: "Open Menu bar reading and choose a value such as CPU and memory. If the icon is hidden, click Show Icon.",
                         symbol: "chart.xyaxis.line",
                         keywords: "istat menus istatmenus monitor processor ram usage widget meters cpu와 상시 표시하기 upload download bandwidth 아이스탯 아이스텟 아이스탯메뉴 아이스텟메뉴 시스템모니터링 시스템상태 실시간 통계 성능 점유율 사용량 시피유 메모리 램 네트워크 인터넷 속도 업로드 다운로드 표시하기")
        case .panel:
            return Topic(goal: "Choose quick actions for the AOM panel",
                         destination: "Menu Bar › Panel and Menu",
                         nextStep: "Click Edit Panel… and turn off Follow Workspace to change the order. Click Apply to save.",
                         symbol: "rectangle.grid.2x2",
                         keywords: "customize pins edit menu favorites 패널 메뉴 편집 고정 즐겨찾기 빠른동작 순서")
        case .layout:
            return Topic(goal: "Hide or rearrange menu bar icons",
                         destination: "Menu Bar › Layout",
                         nextStep: "Turn on hiding in General, then drag icons between Shown and Hidden in Layout.",
                         symbol: "menubar.rectangle",
                         keywords: "bartender ice organize items hiding show 아이콘 아이콘숨기기 숨기기 숨김 정리 배치 레이아웃 표시 바텐더")
        case .weather:
            return Topic(goal: "Show the weather for your city",
                         destination: "Menu Bar › Weather",
                         nextStep: "Choose a city, then turn on Show in menu bar.",
                         symbol: "cloud.sun",
                         keywords: "temperature forecast location 날씨 기온 온도 도시 위치")
        case .hotkeys:
            return Topic(goal: "Open menu bar items with the keyboard",
                         destination: "Menu Bar › Hotkeys",
                         nextStep: "Click the shortcut field beside an action and press the keys you want to use.",
                         symbol: "keyboard",
                         keywords: "shortcuts record keybinding 단축키 핫키 키보드")
        case .systemTools:
            return Topic(goal: "Check CPU, memory and disk usage",
                         destination: "System Tools",
                         nextStep: "Check the live meters at the top. Use the category filter to find storage or power controls.",
                         symbol: "gauge.with.dots.needle.50percent",
                         keywords: "performance monitor processor ram storage space energy 시스템도구 시스템모니터 성능 사용량 메모리 디스크 저장공간 전원")
        case .displays:
            return Topic(goal: "Adjust display brightness",
                         destination: "System Tools › Display",
                         nextStep: "Move the brightness slider for your display, then click Apply.",
                         symbol: "display",
                         keywords: "monitor brightness resolution screen external 디스플레이 모니터 화면 밝기 해상도")
        case .audio:
            return Topic(goal: "Set volume for each app",
                         destination: "Audio",
                         nextStep: "Turn on App Audio, then use the volume slider for each app that’s playing sound.",
                         symbol: "speaker.wave.2",
                         keywords: "mixer output speaker headphones soundsource 오디오 소리 음량 볼륨 믹서 스피커 앱별")
        case .clipboard:
            return Topic(goal: "Find something you copied earlier",
                         destination: "Clipboard",
                         nextStep: "Search the history, select a saved item and click Copy to use it again.",
                         symbol: "doc.on.clipboard",
                         keywords: "paste clips pinboard 클립보드 복사 붙여넣기 기록")
        case .focus:
            return Topic(goal: "Start a focus timer",
                         destination: "Focus",
                         nextStep: "Check the session length, then click Start Focus to begin the countdown.",
                         symbol: "timer",
                         keywords: "pomodoro break work 집중 타이머 뽀모도로 휴식")
        case .automation:
            return Topic(goal: "Run an action with a gesture or shortcut",
                         destination: "Automation",
                         nextStep: "Add a trigger, choose the input to watch for and assign an action.",
                         symbol: "bolt",
                         keywords: "trackpad mouse keyboard hotkey macro 자동화 제스처 단축키 트랙패드 마우스 매크로")
        case .windowTiling:
            return Topic(goal: "Snap windows into a layout",
                         destination: "Window Tiling",
                         nextStep: "Choose a display and add a zone set to define where windows snap.",
                         symbol: "rectangle.split.2x1",
                         keywords: "split screen resize rectangle 창정리 창배치 분할 화면 타일링 스냅")
        case .capture:
            return Topic(goal: "Take a screenshot or record the screen",
                         destination: "Capture",
                         nextStep: "Choose Full Screen for a screenshot or Record Screen for a video.",
                         symbol: "camera",
                         keywords: "screen shot recording video 캡처 캡쳐 스크린샷 화면녹화 동영상")
        case .files:
            return Topic(goal: "Keep favorite folders close at hand",
                         destination: "Files",
                         nextStep: "In Favorites, click Add Folder… and select a folder you use often.",
                         symbol: "folder",
                         keywords: "finder file favorites 파일 폴더 즐겨찾기 파인더")
        case .textActions:
            return Topic(goal: "Show actions when you select text",
                         destination: "Text Actions",
                         nextStep: "In Show the Bar When, choose when the action bar should appear.",
                         symbol: "text.cursor",
                         keywords: "selection popup popclip 텍스트 글자 선택 팝업")
        case .folderRules:
            return Topic(goal: "Sort incoming files automatically",
                         destination: "Folder Rules",
                         nextStep: "Click Add Folder… to choose a folder, then New Rule to set a condition and an action.",
                         symbol: "folder.badge.gearshape",
                         keywords: "hazel downloads organize watch 파일 폴더 규칙 정리 다운로드 자동분류")
        }
    }

    static func matching(_ query: String) -> [Self] {
        let terms = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !terms.isEmpty else { return allCases }
        return allCases.filter { route in
            let text = [route.goal, route.destination, route.nextStep, route.keywords].joined(separator: " ").lowercased()
            return terms.allSatisfy { text.contains($0) }
        }
    }
}
