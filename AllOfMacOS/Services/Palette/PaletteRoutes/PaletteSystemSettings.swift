import AOMCore
import Foundation

/// 9.16: the pages of macOS's System Settings, opened from a search
/// ("블루투스 설정", "displays"). The identifiers are those of the Settings
/// extensions in /System/Library/ExtensionKit/Extensions (read on macOS
/// 27.3), the Korean names the ones macOS shows.
struct PaletteSystemSettings: Identifiable {
    /// The extension and, for a part of it, "?Part".
    let pane: String
    let title: String
    let korean: String
    let symbol: String
    /// What else it is looked for by.
    let words: String

    var id: String { "macos.settings." + pane }
    /// The words a search looks at. "설정" alone is every page, so it counts
    /// only beside another word ("블루투스 설정").
    func keywords(besideAnother: Bool) -> String { besideAnother ? words + " settings preferences 설정 환경설정" : words }
    var url: URL? { URL(string: "x-apple.systempreferences:" + pane) }

    private init(_ pane: String, _ title: String, _ korean: String, _ symbol: String, _ words: String) {
        self.pane = pane
        self.title = title
        self.korean = korean
        self.symbol = symbol
        self.words = words
    }

    private static let privacy = "com.apple.settings.PrivacySecurity.extension"

    /// "설정" alone is no page. It is also the end of "재설정" (reset), and
    /// that page alone would stand there as the answer.
    static func pages(for query: String) -> [PaletteSystemSettings] { query == "설정" ? all.filter { !$0.korean.contains("재설정") } : all }

    static let all: [PaletteSystemSettings] = [
        .init("com.apple.wifi-settings-extension", "Wi-Fi", "와이파이", "wifi", "wifi wireless network 무선 인터넷"),
        .init("com.apple.BluetoothSettings", "Bluetooth", "블루투스", "dot.radiowaves.left.and.right", "headphones airpods pair 에어팟 이어폰 연결 기기"),
        .init("com.apple.Network-Settings.extension", "Network", "네트워크", "network", "ethernet dns ip firewall 인터넷 방화벽"),
        .init("com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", "VPN", "VPN", "lock.shield", "vpn 가상 사설망"),
        .init("com.apple.Battery-Settings.extension", "Battery", "배터리", "battery.75percent", "power energy charge low power 전원 충전 저전력"),
        .init("com.apple.systempreferences.GeneralSettings", "General", "일반", "gear", "general"),
        .init("com.apple.SystemProfiler.AboutExtension", "About This Mac", "이 Mac에 관하여", "info.circle", "about serial model memory 정보 모델 일련번호 사양"),
        .init("com.apple.Software-Update-Settings.extension", "Software Update", "소프트웨어 업데이트", "arrow.down.circle", "macos update version 버전 맥 업데이트"),
        .init("com.apple.settings.Storage", "Storage", "저장 공간", "internaldrive", "disk space free 용량 디스크 저장공간"),
        .init("com.apple.AirDrop-Handoff-Settings.extension", "AirDrop & Continuity", "AirDrop 및 연속성", "dot.radiowaves.up.forward", "handoff airplay 에어드롭 핸드오프 에어플레이"),
        .init("com.apple.LoginItems-Settings.extension", "Login Items & Extensions", "로그인 항목", "list.bullet", "startup background extension 시작 프로그램 자동 실행 확장 프로그램"),
        .init("com.apple.Localization-Settings.extension", "Language & Region", "언어 및 지역", "globe", "locale format 나라 국가"),
        .init("com.apple.Date-Time-Settings.extension", "Date & Time", "날짜 및 시간", "calendar.badge.clock", "clock time zone 시계 시간대"),
        .init("com.apple.Sharing-Settings.extension", "Sharing", "공유", "person.2", "file screen sharing computer name 파일 화면 공유 컴퓨터 이름"),
        .init("com.apple.Time-Machine-Settings.extension", "Time Machine", "타임머신", "clock.arrow.circlepath", "backup 백업"),
        .init("com.apple.Transfer-Reset-Settings.extension", "Transfer or Reset", "전송 또는 재설정", "arrow.counterclockwise", "erase migrate 초기화 지우기 옮기기"),
        .init("com.apple.Startup-Disk-Settings.extension", "Startup Disk", "시동 디스크", "externaldrive", "boot 부팅"),
        .init("com.apple.Accessibility-Settings.extension", "Accessibility", "손쉬운 사용", "accessibility", "voiceover zoom contrast 접근성 보이스오버 확대 대비"),
        .init("com.apple.Appearance-Settings.extension", "Appearance", "화면 모드", "circle.lefthalf.filled", "dark light accent 다크 모드 라이트 강조 색상"),
        .init("com.apple.Desktop-Settings.extension", "Desktop & Dock", "데스크탑 및 Dock", "dock.rectangle", "stage manager hot corners 독 바탕화면 핫 코너 스테이지 매니저"),
        .init("com.apple.Displays-Settings.extension", "Displays", "디스플레이", "display", "monitor resolution brightness night shift 모니터 해상도 밝기 화면 나이트 시프트"),
        .init("com.apple.ControlCenter-Settings.extension", "Menu Bar & Control Center", "메뉴 막대", "switch.2", "control center 제어 센터 메뉴바"),
        .init("com.apple.Siri-Settings.extension", "Siri & Apple Intelligence", "Siri", "waveform", "siri apple intelligence 시리 애플 인텔리전스"),
        .init("com.apple.Spotlight-Settings.extension", "Spotlight", "스포트라이트", "magnifyingglass", "search index 검색 색인"),
        .init("com.apple.Wallpaper-Settings.extension", "Wallpaper", "배경화면", "photo", "desktop picture screen saver 바탕화면 그림 화면 보호기"),
        .init("com.apple.Notifications-Settings.extension", "Notifications", "알림", "bell.badge", "alerts badges 알림 배지"),
        .init("com.apple.Sound-Settings.extension", "Sound", "사운드", "speaker.wave.2", "volume output input alert 소리 음량 출력 입력 마이크 스피커"),
        .init("com.apple.Focus-Settings.extension", "Focus Modes", "집중 모드", "moon", "do not disturb 방해 금지"),
        .init("com.apple.Screen-Time-Settings.extension", "Screen Time", "스크린 타임", "hourglass", "usage limits 사용 시간 제한"),
        .init("com.apple.Lock-Screen-Settings.extension", "Lock Screen Options", "잠금 화면", "lock.display", "sleep screen off password 화면 끄기 암호 요구 시간"),
        .init("com.apple.Touch-ID-Settings.extension", "Touch ID & Password", "Touch ID 및 암호", "touchid", "fingerprint login password 터치 아이디 지문 비밀번호"),
        .init("com.apple.Users-Groups-Settings.extension", "Users & Groups", "사용자 및 그룹", "person.crop.circle", "account login 계정 로그인"),
        .init("com.apple.systempreferences.AppleIDSettings", "Apple Account", "Apple 계정", "apple.logo", "apple id icloud 애플 아이디 아이클라우드"),
        .init("com.apple.Internet-Accounts-Settings.extension", "Internet Accounts", "인터넷 계정", "at", "google mail calendar 구글 메일 캘린더 계정"),
        .init("com.apple.WalletSettingsExtension", "Wallet & Apple Pay", "지갑 및 Apple Pay", "creditcard", "card 카드 애플페이 결제"),
        .init("com.apple.Keyboard-Settings.extension", "Keyboard", "키보드", "keyboard", "input source shortcuts dictation text replacement 입력 소스 단축키 받아쓰기 한영"),
        .init("com.apple.Mouse-Settings.extension", "Mouse", "마우스", "computermouse", "tracking scroll 속도 스크롤"),
        .init("com.apple.Trackpad-Settings.extension", "Trackpad", "트랙패드", "rectangle.and.hand.point.up.left", "tap click gesture 탭 클릭 제스처"),
        .init("com.apple.Print-Scan-Settings.extension", "Printers & Scanners", "프린터 및 스캐너", "printer", "print scan 인쇄 스캔 프린트"),
        .init(privacy, "Privacy & Security", "개인정보 보호 및 보안", "hand.raised", "gatekeeper filevault 권한 보안 파일볼트"),
        .init(privacy + "?" + AOMPermission.accessibility.paneName, "Accessibility Access", "손쉬운 사용 권한", "hand.raised", "privacy permission allow 허용 접근성"),
        .init(privacy + "?" + AOMPermission.screenRecording.paneName, "Screen Recording Access", "화면 기록 권한", "hand.raised", "privacy permission allow 허용 화면 녹화 캡처"),
        .init(privacy + "?" + AOMPermission.fullDiskAccess.paneName, "Full Disk Access", "전체 디스크 접근 권한", "hand.raised", "privacy permission allow 허용"),
        .init(privacy + "?" + AOMPermission.microphone.paneName, "Microphone Access", "마이크 권한", "hand.raised", "privacy permission allow 허용"),
        .init(privacy + "?Privacy_Camera", "Camera Access", "카메라 권한", "hand.raised", "privacy permission allow 허용"),
    ]
}
