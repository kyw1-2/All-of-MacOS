import Foundation

enum SetupGuideLanguage: String {
    case english = "en"
    case korean = "ko"

    static func preferred(_ languages: [String]) -> Self {
        for identifier in languages {
            if let code = Locale.Language(identifier: identifier).languageCode?.identifier,
               let supported = Self(rawValue: code) { return supported }
        }
        return .english
    }
}

extension AOMSetupRoute {
    struct GuideCopy {
        let goal: String
        let nextStep: String
    }

    func guideCopy(in language: SetupGuideLanguage) -> GuideCopy {
        guard language == .korean else { return GuideCopy(goal: goal, nextStep: nextStep) }
        switch self {
        case .stats:
            return GuideCopy(goal: "메뉴 막대에 CPU·메모리 사용량이나 네트워크 속도 표시하기",
                             nextStep: "‘Menu bar reading’에서 ‘CPU and memory’나 ‘Network speed’를 선택하세요. AOM 아이콘이 안 보이면 ‘Show Icon’을 누르세요.")
        case .panel:
            return GuideCopy(goal: "AOM 패널의 빠른 동작 편집하기",
                             nextStep: "‘Edit Panel…’을 열고 ‘Follow Today’를 끄세요. 순서를 바꾼 뒤 ‘Apply’를 눌러 저장하세요.")
        case .layout:
            return GuideCopy(goal: "메뉴 막대 아이콘 숨기기와 순서 바꾸기",
                             nextStep: "숨김 기능이 꺼져 있으면 ‘Turn On’을 누르세요. 필요하면 손쉬운 사용(Accessibility) 권한을 허용한 뒤 아이콘을 ‘Hidden’이나 ‘Shown’으로 끌어 놓으세요.")
        case .weather:
            return GuideCopy(goal: "메뉴 막대에 우리 동네 날씨 표시하기",
                             nextStep: "‘Choose…’에서 도시를 선택하고 ‘Show in menu bar’를 켜세요. 다른 도시로 바꿀 때는 ‘Change…’를 누르세요.")
        case .hotkeys:
            return GuideCopy(goal: "단축키로 메뉴 막대 항목 열기",
                             nextStep: "원하는 동작 옆의 단축키 입력란을 클릭하고 사용할 키 조합을 누르세요.")
        case .launcherShortcut:
            return GuideCopy(goal: "런처를 여는 단축키 변경하기",
                             nextStep: "‘From Any App’에서 ‘Launcher’ 옆의 단축키를 선택하세요. 다른 앱과 충돌하면 안내를 확인하세요.")
        case .systemTools:
            return GuideCopy(goal: "CPU와 메모리, 디스크 사용량 확인하기",
                             nextStep: "화면 위쪽에서 현재 사용량을 확인하세요. 저장 공간이나 전원 설정은 아래에서 해당 분류를 선택하면 볼 수 있습니다.")
        case .displays:
            return GuideCopy(goal: "모니터별 화면 밝기 조절하기",
                             nextStep: "원하는 모니터의 밝기 슬라이더를 움직인 뒤 ‘Apply’를 누르세요. 원래 값으로 되돌리려면 적용 전에 ‘Revert’를 누르세요.")
        case .audio:
            return GuideCopy(goal: "앱마다 소리 크기 조절하기",
                             nextStep: "‘App mixing’을 켜고 소리가 재생 중인 앱의 음량 슬라이더를 움직이세요.")
        case .clipboard:
            return GuideCopy(goal: "전에 복사한 내용 다시 찾기",
                             nextStep: "클립보드 기록을 검색하세요. 원하는 항목을 선택하고 ‘Copy’를 누르면 다시 붙여넣을 수 있습니다.")
        case .focus:
            return GuideCopy(goal: "쉬고 있는 앱 끝내기",
                             nextStep: "‘Idle Apps’에 앱을 추가하고 숨기거나 끝낼 때를 고르세요. 휴식 알림이 필요하면 켜세요.")
        case .automation:
            return GuideCopy(goal: "제스처나 단축키로 동작 실행하기",
                             nextStep: "‘New Automation’을 누르고 사용할 제스처나 단축키를 선택하세요. 그 입력에 연결할 동작을 지정하세요.")
        case .windowTiling:
            return GuideCopy(goal: "화면을 나눠 창 배치하기",
                             nextStep: "모니터를 선택하고 영역 세트를 추가하세요. 각 영역에 창을 끌어 놓을 때 맞춰질 위치와 크기를 정할 수 있습니다.")
        case .capture:
            return GuideCopy(goal: "스크린샷 찍기와 화면 녹화하기",
                             nextStep: "전체 화면을 이미지로 저장하려면 ‘Full Screen’을, 동영상으로 녹화하려면 ‘Record Screen’을 선택하세요.")
        case .files:
            return GuideCopy(goal: "자주 쓰는 폴더를 즐겨찾기에 추가하기",
                             nextStep: "‘Favorites’에서 ‘Add Folder…’를 누르고 자주 쓰는 폴더를 선택하세요.")
        case .textActions:
            return GuideCopy(goal: "텍스트를 선택할 때 도구 막대 표시하기",
                             nextStep: "‘Selection Bar’를 선택하고 ‘Text Actions’를 켜세요. ‘Show the Bar When’에서 도구 막대가 나타날 조건을 정하세요.")
        case .folderRules:
            return GuideCopy(goal: "폴더에 들어오는 파일 자동으로 분류하기",
                             nextStep: "‘Add Folder…’로 폴더를 선택하세요. ‘New Rule’을 눌러 어떤 파일에 어떤 작업을 할지 정하세요.")
        }
    }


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
                         keywords: "istat menus istatmenus monitor processor ram usage widget meters cpu와 상시 upload download bandwidth 아이스탯 아이스텟 아이스탯메뉴 아이스텟메뉴 시스템모니터링 시스템상태 실시간 통계 성능 점유율 사용량 시피유 메모리 램 네트워크 인터넷 속도 업로드 다운로드 표시하기")
        case .panel:
            return Topic(goal: "Choose quick actions for the AOM panel",
                         destination: "Menu Bar › Panel and Menu",
                         nextStep: "Click Edit Panel… and turn off Follow Today to change the order. Click Apply to save.",
                         symbol: "rectangle.grid.2x2",
                         keywords: "customize pins edit menu favorites 패널 메뉴 편집 고정 즐겨찾기 빠른동작 순서")
        case .layout:
            return Topic(goal: "Hide or rearrange menu bar icons",
                         destination: "Menu Bar › Arrange Icons",
                         nextStep: "If hiding is off, click Turn On Hiding. Allow Accessibility if prompted, select an icon by name, then choose Move to. Drag Layout is also available.",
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
                         destination: "Menu Bar › Keyboard Shortcuts",
                         nextStep: "Click the shortcut field beside an action and press the keys you want to use.",
                         symbol: "keyboard",
                         keywords: "shortcuts record keybinding 단축키 핫키 키보드")
        case .launcherShortcut:
            return Topic(goal: "Change the Launcher shortcut",
                         destination: "Settings › Shortcuts",
                         nextStep: "Under From Any App, choose the shortcut next to Launcher and check for conflicts.",
                         symbol: "command",
                         keywords: SettingsSearch.launcherNames.sorted().joined(separator: " ") + " spotlight shortcuts")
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
                         nextStep: "Turn on App mixing, then use the volume slider for each app that’s playing sound.",
                         symbol: "speaker.wave.2",
                         keywords: "mixer output speaker headphones soundsource 오디오 소리 음량 볼륨 믹서 스피커 앱별")
        case .clipboard:
            return Topic(goal: "Find something you copied earlier",
                         destination: "Clipboard",
                         nextStep: "Search the history, select a saved item and click Copy to use it again.",
                         symbol: "doc.on.clipboard",
                         keywords: "paste clips pinboard 클립보드 복사 붙여넣기 기록")
        case .focus:
            return Topic(goal: "Quit apps you left idle",
                         destination: "Focus",
                         nextStep: "Add an app under Idle Apps and choose when to hide or quit it; turn on a break reminder if you want one.",
                         symbol: "eye",
                         keywords: "idle memory break reminder eye stand 집중 유휴 앱 메모리 휴식 알림")
        case .automation:
            return Topic(goal: "Run an action with a gesture or shortcut",
                         destination: "Automation",
                         nextStep: "Click New Automation, choose the input to watch for and assign an action.",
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
                         nextStep: "Select Selection Bar and turn on Text Actions. Under Show the Bar When, choose what brings up the bar.",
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
        // Resolve chords before splitting punctuation. Otherwise ⌘Space
        // becomes "space" and can match disk space or Workspace.
        if SettingsSearch.literalShortcutID(query) == "launcherShortcut" { return [.launcherShortcut] }
        let terms = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !terms.isEmpty else { return query.allSatisfy(\.isWhitespace) ? allCases : [] }
        // A mention in the instructions is less useful than the actual task.
        // For example, “아이콘” should lead to Layout before the Show Icon tip.
        var tasks: [Self] = []
        var instructions: [Self] = []
        for route in allCases {
            let korean = route.guideCopy(in: .korean)
            let title = [route.goal, korean.goal, route.destination, route.keywords].joined(separator: " ").lowercased()
            if terms.allSatisfy({ title.contains($0) }) {
                tasks.append(route)
            } else {
                let text = title + " " + route.nextStep.lowercased() + " " + korean.nextStep.lowercased()
                if terms.allSatisfy({ text.contains($0) }) { instructions.append(route) }
            }
        }
        return tasks + instructions
    }
}
