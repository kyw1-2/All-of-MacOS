import AOMCore
import SwiftUI

/// Shared by the sidebar, feature directory and command search. Persisted tab IDs stay stable.
/// 9.0-d (redesign spec, "사이드바"; Linear's and Arc's grouped sidebars):
/// five groups by what a person is doing — Now (Today, Recap), Make,
/// Arrange, Run and Machine — in place of 8.18's four.
enum AOMFeatureGroup: String, CaseIterable, Identifiable {
    case now, make, arrange, run, machine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: "Overview"
        case .make: "Capture & Text"
        case .arrange: "Windows & Files"
        case .run: "Automation & Focus"
        case .machine: "Mac & Audio"
        }
    }

    /// What its pages are for, over them in All Tools.
    var purpose: String {
        switch self {
        case .now: "What is on, next and done today"
        case .make: "Capture, copy and work with text"
        case .arrange: "Put windows, menu bar icons and files in place"
        case .run: "Let something happen by itself"
        case .machine: "Sound, network, battery and storage"
        }
    }

    var tabs: [AOMMainTab] {
        switch self {
        case .now: [.home, .insights]
        case .make: [.capture, .clipboard, .textActions]
        case .arrange: [.snapping, .menuBar, .files]
        case .run: [.gestures, .folderRules, .focus]
        case .machine: [.audio, .tools]
        }
    }
}

extension AOMMainTab {
    var discoveryKeywords: String {
        switch self {
        case .home: "home workspace overview 홈 작업공간"
        case .capture: "screenshot record video OCR ruler annotate scrolling 캡처 스크린샷 녹화 화면 텍스트 추출 자"
        case .clipboard: "copy paste history pinboard snippet 클립보드 복사 붙여넣기 기록"
        case .textActions: "selection popclip translate click hints 선택 번역 텍스트 클릭 힌트"
        case .files: "open save dialog shelf recent 파일 열기 저장 선반 최근"
        case .folderRules: "tidy downloads rename move organize 폴더 규칙 정리 다운로드 이름 변경"
        case .focus: "idle apps memory break reminders eye stand 집중 유휴 앱 메모리 휴식 알림"
        case .gestures: "gesture shortcut keyboard mouse trackpad macro automation 제스처 단축키 키보드 마우스 자동화"
        case .snapping: "window snap tiling zone layout display 창 타일링 배치 영역 모니터"
        case .audio: "sound volume EQ equalizer output microphone HomePod AirPlay 소리 볼륨 오디오 마이크 홈팟"
        case .tools: "network battery fan storage cleanup VPN homebrew system 시스템 네트워크 배터리 팬 저장공간 청소"
        case .menuBar: "menubar menu bar weather ice bartender hidden icons status bar scripts swiftbar xbar plugins 메뉴바 날씨 아이콘 숨기기 스크립트"
        case .insights: "statistics usage activity stats 통계 사용 활동"
        }
    }
}

enum AOMFeatureSearch {
    static func matches(_ tab: AOMMainTab, query: String) -> Bool {
        let text = "\(tab.title) \(tab.subtitle) \(tab.discoveryKeywords) \(AOMExtra.findable(at: .page(tab)))"
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains(String($0)) }
    }
    static func results(query: String, group: AOMFeatureGroup?) -> [AOMMainTab] {
        (group?.tabs ?? AOMFeatureGroup.allCases.flatMap(\.tabs)).filter { matches($0, query: query) }
    }
}

extension SettingsCategory {
    var discoveryKeywords: String {
        switch self {
        case .menuBar:
            "icons layout weather panel hotkeys system stats cpu memory network 메뉴 막대 아이콘 배치 날씨 패널 단축키 "
                + AOMSetupRoute.stats.keywords
        case .changed: "changed modified default reset undo history who changed 바꾼 설정 변경 기록 되돌리기 기본값"
        case .general: "launcher hud browser links router startup 런처 브라우저 링크 시작"
        case .appearance: "appearance theme dark light hue contrast accent glass 모양 테마 다크 라이트 색상 대비 유리"
        case .contexts: "context class build everyday auto calendar 컨텍스트 수업 개발 일상 자동 캘린더"
        case .modules: "modules tools on off turn 모듈 도구 켜기 끄기"
        case .windows: "window tiling snap swipe dock mission control gestures trackpad 창 타일링 스냅 독 미션 컨트롤 제스처 트랙패드"
        case .input: "input sources language korean english dictation typing 입력 소스 언어 한영 한글 받아쓰기 타자"
        case .capture: "screenshot recording OCR export 스크린샷 녹화 캡처 저장"
        case .clipboard: "paste privacy history retention copy 클립보드 붙여넣기 보관 개인정보"
        case .automation: "hyper key remap caps lock keyboard mouse trackpad 하이퍼 키 리매핑 키보드 마우스 트랙패드"
        case .ai: "ai llm claude anthropic openai deepseek ollama apple intelligence api key model 인공지능 모델 키"
        case .shortcuts: "hotkey shortcut keyboard 단축키 키보드"
        case .permissions: "privacy permissions accessibility screen recording input monitoring 개인정보 권한 접근성 화면 기록 입력 모니터링"
        case .data: "advanced data backup restore import export profile reset 고급 데이터 백업 복원 가져오기 내보내기 프로필 초기화"
        case .about: "version update release 버전 업데이트"
        }
    }
    func matchesDiscovery(_ query: String) -> Bool {
        SettingsSearch.matches(query: query, title: title, subtitle: "Settings 설정", keywords: [discoveryKeywords, AOMExtra.findable(at: .settings(self))])
    }
}

/// All Tools' scopes: every page, one group, or the Setup Guide's topics.
enum AOMDirectoryScope: Hashable {
    case all, group(AOMFeatureGroup), utilities, setup

    var group: AOMFeatureGroup? { if case .group(let group) = self { group } else { nil } }

    var name: String {
        switch self {
        case .all: "All Tools"
        case .group(let group): group.title
        case .utilities: "Utilities"
        case .setup: "Setup Guide"
        }
    }

    var searchesSettings: Bool { self == .all }
}

struct AOMFeatureDirectory: View {
    let open: (AOMMainTab) -> Void
    @Binding var query: String
    @Binding var scope: AOMDirectoryScope
    @Binding var focusSearch: Bool
    let openUtility: (AOMUtilityLink) -> Void
    @FocusState private var searchFocused: Bool
    /// 7.65: the Setup Guide speaks the Mac's language (Korean or English);
    /// its search finds either.
    private static let language = SetupGuideLanguage.preferred(Locale.preferredLanguages)

    private var searchPrompt: String {
        switch scope {
        case .all: Self.language == .korean ? "모든 도구 및 설정 검색" : "Search all tools and settings"
        case .setup: Self.language == .korean ? "설정 가이드 검색" : "Search Setup Guide"
        default: "Search \(scope.name)"
        }
    }

    var body: some View {
        let found = self.found
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textSecondary)
                    TextField(searchPrompt, text: $query)
                        .textFieldStyle(.plain).focusEffectDisabled().focused($searchFocused)
                        .accessibilityLabel(searchPrompt)
                        .onSubmit { openByReturn() }
                    if !query.isEmpty {
                        AOMIconButton("xmark.circle.fill", label: "Clear tool search") { query = ""; searchFocused = true }
                    } else { AOMKeycap(text: "⌘F") }
                }
                .font(AOMFont.entry)
                .padding(.horizontal, AOMSpace.x4)
                .frame(height: ClipboardSearchBar.height)
                .aomCardBackground(radius: ClipboardSearchBar.height / 2)
                .overlay { if searchFocused { Capsule().aomInnerLine(AOMColor.accent, width: 2) } }
                // A guide, not a kind of tool: beside the search, not among
                // the groups, where it stood alone on a second line.
                Button(scope == .setup ? "Show All Tools" : "Setup Guide") { scope = scope == .setup ? .all : .setup }
                    .buttonStyle(AOMSoftButtonStyle())
                    .help(scope == .setup ? "Back to every tool" : "What to set up first, by what you want to do")
            }
            AOMScopeBar(items: Self.scopes, selection: $scope, accessibilityLabel: "Group")
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("workspace.tools", ["count": found.pages.count, "utilities": found.utilities.count,
                                                  "filtered": !query.isEmpty, "scope": scope.name])
#endif
            if !query.aomIsBlank || scope != .all {
                HStack(spacing: AOMSpace.x2) {
                    Text(query.aomIsBlank ? scope.group?.purpose ?? found.summary : found.count == 1 ? "1 match" : "\(found.count) matches")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    Spacer(minLength: 0)
                    if scope != .all, !query.aomIsBlank {
                        Button("Search All Tools") { scope = .all; searchFocused = true }.controlSize(.small)
                    }
                }
            }
            if found.isEmpty {
                AOMEmptyState("No matching tools", systemImage: "magnifyingglass",
                              message: "Try a task like screenshot, clipboard or audio, or browse all tools.") {
                    Button("Show All Tools") { query = ""; scope = .all }
                }
            } else {
                if query.aomIsBlank && scope == .all {
                    // 9.23: a utility stands with the pages it belongs to, not in a second wall after them.
                    ForEach(AOMFeatureGroup.allCases) { group in
                        let pages = group.tabs.filter(found.pages.contains)
                        let utilities = found.utilities.filter { $0.group == group }
                        if !pages.isEmpty || !utilities.isEmpty {
                            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                                AOMSectionTitle(group.title, help: group.purpose)
                                directoryRows(pages: pages, utilities: utilities)
                            }
                        }
                    }
                } else {
                    if !found.pages.isEmpty {
                        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                            AOMSectionTitle("Pages")
                            directoryRows(pages: found.pages, utilities: [])
                        }
                    }
                    if !found.utilities.isEmpty {
                        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                            AOMSectionTitle("Utilities")
                            directoryRows(pages: [], utilities: found.utilities)
                        }
                    }
                }
                if !found.topics.isEmpty {
                    AOMSection(scope == .setup ? nil : "Setup Guide") {
                        ForEach(found.topics) { route in setupRow(route) }
                    }
                }
                if !found.settings.isEmpty {
                    AOMSection("Matching Settings") {
                        ForEach(found.settings) { category in
                            Button { AOMSettingsLink.open(category) } label: {
                                HStack {
                                    Label { Text("\(category.title) Settings") } icon: {
                                        AOMIconTile(identity: category.identity)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                                }
                                .padding(AOMSpace.x3).contentShape(Rectangle())
                            }.buttonStyle(AOMRowButtonStyle())
                        }
                    }
                }
            }
        }
        .onChange(of: focusSearch, initial: true) { _, requested in
            if requested { searchFocused = true; focusSearch = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: AOMToolbarSearchField.previewSearch)) { note in
            if PresetManager.isUIPreview, let text = note.object as? String { query = text }
        }
    }

    private func directoryRows(pages: [AOMMainTab], utilities: [AOMUtilityLink]) -> some View {
        AOMDirectoryGrid {
            ForEach(pages) { tab in AOMDirectoryRow(tab: tab) { open(tab) } }
            ForEach(utilities) { link in AOMDirectoryRow(link: link, open: openUtility) }
        }
    }

    /// Return opens the one page the words mean, else the one utility, the
    /// first topic or the first Settings pane. What starts at once (Cleaning
    /// Mode) is only started by its own row.
    private func openByReturn() {
        guard !query.aomIsBlank else { return }
        let found = self.found
        switch AOMDirectoryReturn.target(pages: found.pages.count, utilities: found.utilities.count, topics: found.topics.count,
                                         settings: found.settings.count, utilityStarts: found.utilities.first?.startsAtOnce == true) {
        case .page: if let tab = found.pages.first { open(tab) }
        case .utility: if let link = found.utilities.first { openUtility(link) }
        case .topic: found.topics.first?.open()
        case .settings: if let category = found.settings.first { AOMSettingsLink.open(category) }
        case nil: break
        }
    }

    private struct Found {
        var pages: [AOMMainTab] = []
        var utilities: [AOMUtilityLink] = []
        var settings: [SettingsCategory] = []
        var topics: [AOMSetupRoute] = []
        var count: Int { pages.count + utilities.count + settings.count + topics.count }
        var isEmpty: Bool { count == 0 }
        var summary: String {
            [pages.isEmpty ? nil : "\(pages.count) pages", utilities.isEmpty ? nil : "\(utilities.count) utilities",
             topics.isEmpty ? nil : "\(topics.count) topics", settings.isEmpty ? nil : "\(settings.count) settings"].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var found: Found {
        let first = places(for: query)
        guard first.isEmpty, let other = HangulLayoutConverter.otherLayout(query) else { return first }
        return places(for: other)
    }

    private func places(for query: String) -> Found {
        let searching = !query.aomIsBlank
        if scope == .setup {
            return Found(topics: AOMSetupRoute.matching(query))
        }
        let candidates = searching ? AOMUtilityLink.matching(query) : AOMUtilityLink.all
        let utilities = candidates.filter { scope.group == nil || $0.group == scope.group }
        if scope == .utilities { return Found(utilities: utilities) }
        return Found(pages: AOMFeatureSearch.results(query: query, group: scope.group).filter { $0 != .home },
                     utilities: utilities,
                     settings: searching && scope.searchesSettings ? SettingsCategory.allCases.filter { $0.matchesDiscovery(query) } : [],
                     topics: searching && scope.searchesSettings ? AOMSetupRoute.matching(query) : [])
    }

    /// A topic: what you want to do, the next step and where; opens the place.
    private func setupRow(_ route: AOMSetupRoute) -> some View {
        let copy = route.guideCopy(in: Self.language)
        return Button { route.open() } label: {
            HStack(spacing: AOMSpace.x3) {
                AOMCatalogRow(copy.goal, symbol: route.symbol, detail: copy.nextStep, footnote: route.destination)
                Image(systemName: "chevron.right").aomText(AOMFont.caption.weight(.semibold), AOMColor.textTertiary)
            }
            .padding(AOMSpace.x3)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .accessibilityLabel(Self.language == .korean ? "\(copy.goal). \(route.destination) 열기" : "Open \(route.destination). \(copy.goal)")
        .accessibilityHint(Text(copy.nextStep))
    }

    /// Pure: the pages under their groups, in the sidebar's order.
    static func byPurpose(_ tabs: [AOMMainTab]) -> [(AOMFeatureGroup?, [AOMMainTab])] {
        AOMFeatureGroup.allCases.compactMap { group in
            let held = group.tabs.filter(tabs.contains)
            return held.isEmpty ? nil : (group, held)
        }
    }

    private static let scopes: [AOMScopeItem<AOMDirectoryScope>] = [AOMScopeItem(id: .all, title: "All")]
        + AOMFeatureGroup.allCases.map { AOMScopeItem(id: .group($0), title: $0.title) }
        + [AOMScopeItem(id: .utilities, title: "Utilities")]
}

/// The places and utilities as quiet grouped rows, one or two to a row; every page fits
/// at the minimum window size.
struct AOMDirectoryGrid<Rows: View>: View {
    @ViewBuilder let rows: Rows
    @State private var columns = 1

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x4), count: columns),
                  alignment: .leading, spacing: AOMSpace.x1) { rows }
        .onGeometryChange(for: Int.self, of: { AOMDirectoryColumnPolicy.columns(width: $0.size.width) }) { columns = $0 }
    }
}

enum AOMDirectoryColumnPolicy {
    nonisolated static func columns(width: CGFloat) -> Int { width >= 600 ? 2 : 1 }
}

/// A place or a utility: its icon tile, its name and what it is for.
struct AOMDirectoryRow: View {
    let identity: AOMIdentity
    let title: String
    let detail: String
    var keys: String?
    /// Said only where a press starts something instead of opening it.
    var verb: String?
    let action: () -> Void

    init(tab: AOMMainTab, action: @escaping () -> Void) {
        identity = tab.identity
        title = tab.title
        detail = tab.subtitle
        keys = tab.pageShortcutLabel
        self.action = action
    }

    init(link: AOMUtilityLink, open: @escaping (AOMUtilityLink) -> Void) {
        identity = AOMIdentity(symbol: link.symbol, color: link.tint.bottomColor, tint: link.tint)
        title = link.title
        detail = link.detail
        verb = link.startsAtOnce ? "Start" : nil
        action = { open(link) }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: identity.symbol)
                    .font(AOMFont.body.weight(.medium))
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.row, height: AOMIcon.row)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).aomText(AOMFont.body.weight(.semibold), AOMColor.text).lineLimit(1)
                    Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                }
                Spacer(minLength: AOMSpace.x1)
                // 8.4 (design-8.4 R4): the shortcut is always shown, not on hover.
                if let words = verb ?? keys { Text(words).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize() }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1)
            .frame(maxWidth: .infinity, minHeight: AOMSize.directoryRow, alignment: .leading)
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .help(detail)
        .accessibilityLabel("\(verb ?? "Open") \(title)")
        .accessibilityHint(detail)
    }
}

/// The utilities that have no page of their own: some open a window or run at
/// once, some are a Settings pane.
struct AOMUtilityLink: Identifiable {
    enum Target {
        case settings(String), page(AOMMainTab), run(@MainActor () -> Void)
    }

    let id: String
    let title: String
    let detail: String
    let symbol: String
    let tint: AOMTint
    let target: Target

    var group: AOMFeatureGroup {
        switch id {
        case "colorStudio", "convert", "fitSize", "hangulText", "excelCSV", "pictureSteps", "clickHints", "clipFile", "reviewScreenText": .make
        case "displays", "floatingMenus", "compareConflict", "downloadSource", "sharePreparation": .arrange
        case "cheatSheet", "hyperKey", "shortcuts", "explainShortcut": .run
        default: .machine
        }
    }

    /// These require an explicit Start click; submitting a search never captures the screen.
    var startsAtOnce: Bool { id == "cleaning" || id == "reviewScreenText" }

    /// What it is looked for by, besides its name.
    private static let words: [String: String] = [
        "mirror": "webcam meeting 거울 미러 카메라 마이크 회의 화상",
        "colorStudio": "colour picker hex palette 색상 색 컬러 스포이드 팔레트 대비",
        "twoFactor": "two factor otp authenticator 인증 코드 이중 2단계 오티피",
        "convert": "converter mp4 mp3 heic webp 변환 영상 동영상 소리 사진 이미지 형식",
        "fitSize": "compress reduce shrink smaller attachment mb 압축 용량 크기 줄이기 첨부 사진",
        "hangulText": "hangul hwpx document markdown 한글 문서 변환 텍스트",
        "excelCSV": "csv encoding cp949 utf-8 엑셀 한글 깨짐 인코딩 거래내역",
        "pictureSteps": "guide how to numbered combine screenshots 설명서 순서 번호 합치기 스크린샷",
        "cleaning": "clean keyboard wipe lock 청소 닦기 키보드 잠금 화면",
        "cheatSheet": "hotkeys cheat sheet keyboard 단축키 목록 키보드",
        "floatingMixer": "volume sound equalizer 믹서 볼륨 소리 앱별",
        "displays": "monitor screen resolution 모니터 디스플레이 화면 밝기 해상도 배치",
        "floatingMenus": "palette widget 메뉴 팔레트 위젯 띄우기",
        "clickHints": "keyboard mouse click letters 클릭 힌트 키보드 마우스 없이",
        "hyperKey": "caps lock remap modifier 하이퍼 키 캡스락 바꾸기 리매핑",
        "inputSources": "language keyboard 입력 소스 한영 전환 언어",
        "linkRules": "default browser url router 브라우저 링크 기본 주소",
        "shortcuts": "hotkeys keyboard 단축키 키보드",
        "clipFile": "clipboard save export drag as file picture text 클립보드 파일 저장 드래그",
        "compareConflict": "compare conflict duplicate taken name replace transfer files 파일 비교 이름 충돌 중복",
        "downloadSource": "origin URL metadata wherefroms 다운로드 출처 원본 주소",
        "sharePreparation": "submission images metadata privacy PNG photo copy GPS 공유 사본 준비 사진 제출 메타데이터",
        "reviewScreenText": "OCR review edit numbers text capture 화면 글자 검토 숫자 교정 복사",
        "ejectDiagnostics": "disk USB volume unmount error 외장 디스크 추출 실패",
        "explainShortcut": "gesture automation collision diagnostics 단축키 충돌 진단",
        "networkConnections": "listeners ports sockets traffic nettop firewall outbound 네트워크 연결 포트 트래픽",
    ]

    /// Those that hold every word of a search.
    @MainActor static func matching(_ query: String) -> [AOMUtilityLink] {
        let wanted = query.split(whereSeparator: \.isWhitespace)
        guard !wanted.isEmpty else { return [] }
        return all.filter { link in
            let text = "\(link.title) \(link.detail) \(words[link.id] ?? "")"
            return wanted.allSatisfy { text.localizedStandardContains(String($0)) }
        }
    }

    @MainActor static let all: [AOMUtilityLink] = [
        .init(id: "mirror", title: "Mirror", detail: "Camera and microphone before a meeting", symbol: "video.fill", tint: .green,
              target: .run { AOMMirror.shared.show() }),
        .init(id: "colorStudio", title: "Color Studio", detail: "Picked colors, formats and contrast", symbol: "paintpalette.fill", tint: .fuchsia,
              target: .run { AOMColorShelf.open() }),
        .init(id: "twoFactor", title: "2FA Codes", detail: "Two-factor codes after Touch ID", symbol: "lock.shield.fill", tint: .graphite,
              target: .run { AOMFileToolsLauncher.twoFactorCodes() }),
        .init(id: "convert", title: "Convert Media", detail: "Videos, sounds and images to other formats", symbol: "photo.fill.on.rectangle.fill", tint: .purple,
              target: .run { AOMFileToolsLauncher.convertMedia() }),
        .init(id: "fitSize", title: "Fit to a Size", detail: "Pictures, PDFs and films no larger than a limit", symbol: "arrow.down.right.and.arrow.up.left", tint: .orange,
              target: .run { AOMFileToolsLauncher.fitToSize() }),
        .init(id: "hangulText", title: "HWP to Text", detail: "A Hangul document as Markdown, tables included", symbol: "doc.richtext", tint: .sky,
              target: .run { HangulText.pick() }),
        .init(id: "excelCSV", title: "CSV for Excel", detail: "A copy whose Korean Excel reads", symbol: "tablecells", tint: .green,
              target: .run { ExcelCSV.pick() }),
        .init(id: "pictureSteps", title: "Pictures as Steps", detail: "Several pictures numbered in one", symbol: "list.number", tint: .orange,
              target: .run { PictureSteps.pick() }),
        .init(id: "cleaning", title: "Cleaning Mode", detail: "Locks the keys and blacks out the screen", symbol: "lock.display", tint: .sky,
              target: .run { AOMCleaningMode.shared.start() }),
        .init(id: "cheatSheet", title: "Shortcut Sheet", detail: "The front app's shortcuts and yours", symbol: "command", tint: .teal,
              target: .run { GestureHUD.shared.toggleCheatSheet() }),
        .init(id: "floatingMixer", title: "Floating Mixer", detail: "Per-app volume and EQ over any window", symbol: "slider.vertical.3", tint: .fuchsia,
              target: .run { AppAudioMixerService.shared.showPanel() }),
        .init(id: "displays", title: "Displays", detail: "Brightness, resolution and arrangement", symbol: "display", tint: .blue,
              target: .run { DisplayMenu.present() }),
        .init(id: "floatingMenus", title: "Floating Menus", detail: "Palettes and screen widgets", symbol: "filemenu.and.selection", tint: .indigo,
              target: .run { FloatingMenuController.shared.edit() }),
        .init(id: "clickHints", title: "Click Hints", detail: "Click anything from the keyboard", symbol: "keyboard.fill", tint: .teal,
              target: .page(.textActions)),
        .init(id: "hyperKey", title: "Hyper Key and Remaps", detail: "Caps Lock as ⌃⌥⌘⇧, other keys remapped", symbol: "capslock.fill", tint: .ink,
              target: .settings("automation")),
        .init(id: "inputSources", title: "Input Sources", detail: "Korean or English for each app", symbol: "globe", tint: .blue,
              target: .settings("input")),
        .init(id: "linkRules", title: "Browser Links", detail: "Which browser opens a link, without trackers", symbol: "arrow.triangle.branch", tint: .orange,
              target: .settings("sheet:linkRules")),
        .init(id: "shortcuts", title: "Shortcuts", detail: "Capture, clipboard and tool keys", symbol: "command.square.fill", tint: .steel,
              target: .settings("shortcuts")),
        .init(id: "clipFile", title: "Save or Drag Clipboard as File", detail: "Open Clipboard, then select a picture or text", symbol: "doc.badge.plus", tint: .purple,
              target: .page(.clipboard)),
        .init(id: "compareConflict", title: "Compare Before You Replace", detail: "Open Files for a transfer; Compare appears when a name is taken", symbol: "doc.on.doc", tint: .blue,
              target: .page(.files)),
        .init(id: "downloadSource", title: "Download Source", detail: "See the recorded source of a selected file", symbol: "arrow.down.circle", tint: .sky,
              target: .run { DownloadSourceWindow.pick() }),
        .init(id: "sharePreparation", title: "Prepare Sharing Copies", detail: "Choose pictures and check known metadata in new PNG copies", symbol: "photo.badge.checkmark", tint: .teal,
              target: .run { SharePreparationWindow.pick() }),
        .init(id: "reviewScreenText", title: "Review Text Before Copying", detail: "Select a screen region and check recognized text before copying", symbol: "text.viewfinder", tint: .purple,
              target: .run { CaptureCoordinator.shared.reviewTextBeforeCopying() }),
        .init(id: "ejectDiagnostics", title: "Eject Diagnostics", detail: "Identify a volume and explain normal eject errors", symbol: "eject", tint: .graphite,
              target: .run { AOMEjectDiagnosticsWindow.show() }),
        .init(id: "explainShortcut", title: "Explain This Shortcut", detail: "Observe one AOM binding without suppressing its behavior", symbol: "questionmark.diamond", tint: .teal,
              target: .run { ShortcutExplanationView.show() }),
        .init(id: "networkConnections", title: "Network Connections", detail: "Observed listeners, connections and per-app traffic", symbol: "point.3.connected.trianglepath.dotted", tint: .blue,
              target: .run { AOMFileToolsLauncher.connections() })
    ]
}

/// Pure: what Return in the directory's search opens.
enum AOMDirectoryReturn: Equatable {
    case page, utility, topic, settings

    static func target(pages: Int, utilities: Int, topics: Int, settings: Int, utilityStarts: Bool = false) -> Self? {
        if pages > 0 { return pages == 1 ? .page : nil }
        if utilities == 1 { return utilityStarts ? nil : .utility }
        if topics > 0 { return .topic }
        return settings > 0 ? .settings : nil
    }
}
