import AOMCore
import AppKit

/// 9.4 (the utility and new-feature specs of December 24): twenty everyday
/// helpers. Each has a switch of its own, starts off, and runs nothing while it
/// is off: no tap, no observer, no timer.
enum AOMExtra: String, CaseIterable, Identifiable {
    // Windows, keys and sound
    case windowGrab, holdToQuit, volumeLimit, musicGuard, finderCut
    // The Dock
    case dockHide, lastWindowQuit, dockPreviews
    // Finder and the ports
    case finderMenu, cableReport, archivePreview
    // Displays and sleep
    case matchBrightness, builtInDisplay, lidAwake
    // What needed some tuning
    case duckMusic, inUseAlerts, desktopNumber
    // The three from the new-feature spec
    case agentLimits, hangulDocuments, serverWatch
    // 9.5: windows and displays
    case windowReturn, workspaces
    // 9.5: files
    case fileNames, downloadNotice
    // 9.5: the Mac
    case appRest

    var id: String { rawValue }
    var key: String { "AOMExtra.\(rawValue)" }

    /// Where its switch and options are.
    enum Place: Equatable {
        case settings(SettingsCategory)
        case page(AOMMainTab)
    }

    struct Words {
        let title: String
        let detail: String
        let symbol: String
        let place: Place
        /// Its row in Settings, or its section on the page, in words.
        let path: String
        let keywords: [String]
    }

    var title: String { words.title }
    var detail: String { words.detail }
    var symbol: String { words.symbol }
    var place: Place { words.place }
    var path: String { words.path }
    var keywords: [String] { words.keywords }

    /// Those that are finished, for the lists that show them all.
    static let built: [AOMExtra] = [.windowGrab, .holdToQuit, .volumeLimit, .musicGuard, .finderCut,
                                    .dockHide, .lastWindowQuit, .dockPreviews, .finderMenu, .cableReport, .archivePreview,
                                    .matchBrightness, .builtInDisplay, .lidAwake, .duckMusic, .inUseAlerts, .desktopNumber,
                                    .agentLimits, .hangulDocuments, .serverWatch,
                                    .windowReturn, .workspaces, .fileNames, .downloadNotice, .appRest]

    /// The names and words of the helpers at one place, for a search.
    static func findable(at place: Place) -> String {
        built.map(\.words).filter { $0.place == place }.flatMap { [$0.title] + $0.keywords }.joined(separator: " ")
    }

    /// Not switched here: macOS keeps the switch of an app extension, and what
    /// only reads a file when it is asked to has nothing to switch.
    var hasSwitch: Bool { self != .archivePreview && self != .hangulDocuments && self != .cableReport }

    var words: Words {
        switch self {
        case .windowGrab:
            Words(title: "Drag windows from anywhere", detail: "Hold ⌃⌘ and drag any part of a window; the right button resizes it",
                  symbol: "arrow.up.and.down.and.arrow.left.and.right", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["move", "resize", "easy move", "alt drag", "창 옮기기", "창 이동", "아무 데나", "크기 조절", "드래그"])
        case .holdToQuit:
            Words(title: "Hold ⌘Q to quit", detail: "In the apps you choose, a quick ⌘Q does nothing",
                  symbol: "q.square", place: .settings(.automation), path: "Settings › Automation",
                  keywords: ["quit", "command q", "accident", "종료", "실수", "길게 누르기", "앱 끄기", "커맨드 큐"])
        case .volumeLimit:
            Words(title: "Volume limit", detail: "Lowers a loud speaker after waking or when headphones go away",
                  symbol: "speaker.badge.exclamationmark", place: .page(.audio), path: "Audio › Devices & Effects",
                  keywords: ["loud", "wake", "headphones", "unplug", "큰 소리", "음량 제한", "이어폰", "깨어날 때"])
        case .musicGuard:
            Words(title: "Stop Music from opening by itself", detail: "The Play key and earphones no longer open it",
                  symbol: "music.note", place: .page(.audio), path: "Audio › Devices & Effects",
                  keywords: ["notunes", "itunes", "play key", "apple music", "뮤직", "애플 뮤직", "재생 키", "저절로"])
        case .finderCut:
            Words(title: "Cut and paste files in Finder", detail: "⌘X, then ⌘V moves them",
                  symbol: "scissors", place: .page(.files), path: "Files › In Finder",
                  keywords: ["cut", "move", "command x", "잘라내기", "파일 옮기기", "이동", "커맨드 엑스"])
        case .dockHide:
            Words(title: "Click the Dock icon again to hide", detail: "Hides the app in front, or minimizes or cycles its windows",
                  symbol: "dock.arrow.down.rectangle", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["dock", "minimize", "hide", "독", "숨기기", "최소화", "아이콘"])
        case .lastWindowQuit:
            Words(title: "Quit apps when their last window closes", detail: "In the apps you choose",
                  symbol: "rectangle.badge.xmark", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["swift quit", "close", "red button", "마지막 창", "앱 종료", "닫으면", "빨간 단추"])
        case .dockPreviews:
            Words(title: "Window previews in the Dock", detail: "Rest on a Dock icon to see its windows",
                  symbol: "dock.rectangle", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["dockdoor", "hover", "thumbnail", "독", "미리보기", "창 목록", "썸네일"])
        case .finderMenu:
            Words(title: "Finder menu", detail: "New File, Copy Path, Open in Terminal and your folders on a right-click",
                  symbol: "contextualmenu.and.cursorarrow", place: .page(.files), path: "Files › In Finder",
                  keywords: ["right click", "context menu", "new file", "copy path", "terminal", "우클릭", "오른쪽 클릭", "새 파일", "경로 복사", "터미널"])
        case .cableReport:
            Words(title: "Cable & Charging", detail: "What each port carries, and why charging is slow",
                  symbol: "cable.connector", place: .page(.tools), path: "System Tools › Battery",
                  keywords: ["usb", "usb-c", "thunderbolt", "watt", "charger", "speed", "케이블", "충전", "속도", "충전기", "와트"])
        case .archivePreview:
            Words(title: "Archive previews", detail: "Space on a zip or tar shows what is inside",
                  symbol: "doc.zipper", place: .page(.files), path: "Files › In Finder",
                  keywords: ["quick look", "zip", "tar", "압축", "훑어보기", "스페이스바", "미리보기"])
        case .matchBrightness:
            Words(title: "Match external brightness", detail: "Monitors follow the MacBook's screen",
                  symbol: "sun.max", place: .page(.tools), path: "System Tools › Displays",
                  keywords: ["sync brightness", "monitor", "ddc", "밝기", "외장 모니터", "맞추기", "동기화"])
        case .builtInDisplay:
            Words(title: "Turn off the built-in display", detail: "Use only the monitor, with the lid open",
                  symbol: "laptopcomputer.slash", place: .page(.tools), path: "System Tools › Displays",
                  keywords: ["blackout", "disconnect", "clamshell", "내장 화면", "맥북 화면", "끄기", "외장만"])
        case .lidAwake:
            Words(title: "Stay awake with the lid closed", detail: "For a set time, until it gets hot or the battery is low",
                  symbol: "powersleep", place: .page(.tools), path: "System Tools › Battery",
                  keywords: ["clamshell", "lid", "sleep", "amphetamine", "덮개", "안 자기", "잠자기 방지", "닫아도"])
        case .duckMusic:
            Words(title: "Lower music when something else plays", detail: "Music comes back when the video or call ends",
                  symbol: "waveform.badge.minus", place: .page(.audio), path: "Audio › Devices & Effects",
                  keywords: ["duck", "auto pause", "background music", "음악 줄이기", "덕킹", "자동 일시정지"])
        case .inUseAlerts:
            Words(title: "Camera and microphone alerts", detail: "Says when one turns on, and which app it is",
                  symbol: "video.badge.ellipsis", place: .page(.focus), path: "Focus › Camera and Microphone",
                  keywords: ["oversight", "privacy", "webcam", "카메라", "마이크", "켜짐", "알림", "개인정보"])
        case .desktopNumber:
            Words(title: "Desktop number in the menu bar", detail: "Which desktop you are on, beside AOM's icon",
                  symbol: "rectangle.split.3x1", place: .page(.menuBar), path: "Menu Bar › AOM Menu",
                  keywords: ["space", "spaces", "mission control", "whichspace", "데스크탑", "번호", "스페이스"])
        case .agentLimits:
            Words(title: "Agent limits", detail: "What is used of Claude Code’s, Codex’s and Antigravity’s limits",
                  symbol: "gauge.with.dots.needle.67percent", place: .settings(.ai), path: "Settings › AI",
                  keywords: ["claude code", "codex", "antigravity", "gemini", "usage", "rate limit", "quota", "한도", "사용량", "에이전트", "남은", "안티그래비티", "제미나이"])
        case .hangulDocuments:
            Words(title: "HWP to Text", detail: "Copies a Hangul document as Markdown, tables included",
                  symbol: "doc.richtext", place: .page(.files), path: "Files › Tools",
                  keywords: ["hwp", "hwpx", "hangul", "markdown", "한글 문서", "한글 파일", "아래아한글", "한컴", "텍스트 추출"])
        case .serverWatch:
            Words(title: "Server watch", detail: "Load, memory, disk and services of the servers in Files",
                  symbol: "server.rack", place: .page(.files), path: "Files › Servers",
                  keywords: ["ssh", "linux", "uptime", "disk full", "systemd", "서버", "상태", "부하", "디스크", "서비스"])
        case .windowReturn:
            Words(title: "Put windows back on a monitor", detail: "Plugged in again or after sleep, each window goes to the place it had there",
                  symbol: "macwindow.badge.plus", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["monitor", "display", "reconnect", "unplug", "wake", "restore windows", "모니터", "다시 연결", "창 되돌리기", "제자리", "외장"])
        case .fileNames:
            Words(title: "Find any file by its name", detail: "Type / and a name in the launcher: hidden files and those inside apps too",
                  symbol: "doc.text.magnifyingglass", place: .settings(.general), path: "Settings › General",
                  keywords: ["everything", "find file", "hidden", "filename", "locate", "파일 찾기", "이름", "숨김 파일", "에브리띵"])
        case .downloadNotice:
            Words(title: "Tell me when a download is done", detail: "With a button to open it or put it on the shelf",
                  symbol: "arrow.down.circle", place: .settings(.general), path: "Settings › General",
                  keywords: ["download", "finished", "browser", "shelf", "다운로드", "받기", "완료", "알림", "선반"])
        case .appRest:
            Words(title: "Let apps rest in the background", detail: "The ones you choose, while another app is in front",
                  symbol: "moon.zzz", place: .settings(.general), path: "Settings › General",
                  keywords: ["cpu", "battery", "app tamer", "suspend", "pause app", "throttle", "slow", "freeze", "heat", "배터리", "백그라운드", "앱 멈추기", "쉬게", "발열", "느리게"])
        case .workspaces:
            Words(title: "Workspaces", detail: "Groups of windows that a number brings up at once, without the slide",
                  symbol: "square.stack.3d.up", place: .settings(.windows), path: "Settings › Windows",
                  keywords: ["virtual desktop", "spaces", "aerospace", "tiling", "groups", "작업 공간", "가상 데스크탑", "창 묶음", "워크스페이스"])
        }
    }
}

/// What a helper does when it is switched on and off. `stop` puts back whatever
/// it changed on the Mac, and is called when AOM quits as well.
@MainActor
protocol AOMExtraService: AnyObject {
    func start()
    func stop()
    /// One of AOM's settings changed while it runs.
    func settingsChanged()
}

extension AOMExtraService {
    func settingsChanged() {}
}

/// Starts and stops the helpers with their switches.
@MainActor
final class AOMExtras {
    static let shared = AOMExtras()

    private let defaults: UserDefaults
    private let service: (AOMExtra) -> AOMExtraService?
    private var running: [AOMExtra: AOMExtraService] = [:]
    private var observer: NSObjectProtocol?
    private var pending: DispatchWorkItem?

    init(defaults: UserDefaults = .standard, service: @escaping (AOMExtra) -> AOMExtraService? = AOMExtras.service) {
        self.defaults = defaults
        self.service = service
    }

    /// Those that run in the background. The rest work when they are asked.
    static func service(_ extra: AOMExtra) -> AOMExtraService? {
        switch extra {
        case .windowGrab: WindowGrab()
        case .holdToQuit: HoldToQuit()
        case .volumeLimit: VolumeLimit()
        case .musicGuard: MusicGuard()
        case .finderCut: FinderCut()
        case .dockHide: DockHide()
        case .lastWindowQuit: LastWindowQuit()
        case .dockPreviews: DockPreviews()
        case .finderMenu: FinderMenuHost()
        case .matchBrightness: MatchBrightness()
        case .builtInDisplay: BuiltInDisplayOff.shared
        case .lidAwake: LidAwake.shared
        case .duckMusic: DuckMusic()
        case .inUseAlerts: InUseAlerts()
        case .desktopNumber: DesktopNumber.shared
        case .agentLimits: AgentLimitsMonitor.shared
        case .serverWatch: ServerWatch.shared
        case .windowReturn: WindowReturn()
        case .workspaces: Workspaces.shared
        case .fileNames: FileNames.shared
        case .downloadNotice: DownloadNotice.shared
        case .appRest: AppRest.shared
        default: nil
        }
    }

    nonisolated static func isOn(_ extra: AOMExtra, in defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: extra.key) }

    var runningNow: Set<AOMExtra> { Set(running.keys) }

    /// At launch: starts what is on, and hears of settings from then on.
    func begin() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingChanged() }
        }
        // For a set time, and that ended with AOM.
        if Self.isOn(.lidAwake, in: defaults) { defaults.set(false, forKey: AOMExtra.lidAwake.key) }
        BuiltInDisplayOff.settleWhatIsOwed()
        DuckMusic.settleWhatIsOwed()
        refresh()
    }

    /// A slider tells of every step; the helpers hear of it once it rests.
    private func settingChanged() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = self.running
                self.refresh()
                for (extra, service) in self.running where before[extra] === service { service.settingsChanged() }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func refresh() {
        for extra in AOMExtra.allCases where extra.hasSwitch {
            let isOn = Self.isOn(extra, in: defaults)
            if isOn, running[extra] == nil, let service = service(extra) {
                running[extra] = service
                service.start()
            } else if !isOn, let service = running.removeValue(forKey: extra) {
                service.stop()
            }
        }
    }

    func set(_ extra: AOMExtra, on: Bool) {
        guard extra.hasSwitch else { return }
        defaults.set(on, forKey: extra.key)
        refresh()
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
    }

    /// AOM quits: every helper gives back what it holds.
    func end() {
        pending?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let all = running
        running = [:]
        all.values.forEach { $0.stop() }
    }
}

/// The apps a helper is for, or leaves alone: one way to keep them for all of
/// them, the shape of the title-bar snap's paused apps. Any thread.
struct AOMAppList {
    let key: String

    func ids(_ defaults: UserDefaults = .standard) -> [String] { defaults.stringArray(forKey: key) ?? [] }

    func contains(_ bundleID: String?, _ defaults: UserDefaults = .standard) -> Bool {
        guard let bundleID else { return false }
        return ids(defaults).contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
