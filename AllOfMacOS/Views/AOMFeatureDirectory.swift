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
        case .now: "Now"
        case .make: "Make"
        case .arrange: "Arrange"
        case .run: "Run"
        case .machine: "Machine"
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
        let text = "\(tab.title) \(tab.subtitle) \(tab.discoveryKeywords)"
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
        SettingsSearch.matches(query: query, title: title, subtitle: "Settings 설정", keywords: [discoveryKeywords])
    }
}

/// All Tools' scopes: every page, one group, or the Setup Guide's topics.
enum AOMDirectoryScope: Hashable {
    case all, group(AOMFeatureGroup), setup

    var group: AOMFeatureGroup? { if case .group(let group) = self { group } else { nil } }
}

struct AOMFeatureDirectory: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openSettings) private var openSettings
    @Binding var query: String
    @Binding var scope: AOMDirectoryScope
    @Binding var focusSearch: Bool
    @FocusState private var searchFocused: Bool
    /// 7.65: the Setup Guide speaks the Mac's language (Korean or English);
    /// its search finds either.
    private static let language = SetupGuideLanguage.preferred(Locale.preferredLanguages)

    private var searchPrompt: String {
        if scope == .setup {
            return Self.language == .korean ? "설정 가이드 검색" : "Search Setup Guide"
        }
        return Self.language == .korean ? "도구 및 설정 검색" : "Search tools and settings"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textSecondary)
                TextField(searchPrompt, text: $query)
                    .textFieldStyle(.plain).focusEffectDisabled().focused($searchFocused).accessibilityLabel("Find a tool or task")
                    .onSubmit {
                        let results = pages
                        if results.count == 1, let tab = results.first { appState.selectedMainTab = tab }
                        else if results.isEmpty, let topic = topics.first { topic.open() }
                    }
                if !query.isEmpty {
                    Button { query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear tool search")
                } else { AOMKeycap(text: "⌘F") }
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: 34)
            .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.well + 2, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.well + 2, style: .continuous)
                    .strokeBorder(searchFocused ? AOMColor.accent : AOMColor.hairline, lineWidth: searchFocused ? 1.5 : 0.5)
            }
            ScrollView(.horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    scopeButton("All Tools", value: .all)
                    ForEach(AOMFeatureGroup.allCases) { item in scopeButton(item.title, value: .group(item)) }
                    scopeButton("Setup Guide", value: .setup)
                }
            }.scrollIndicators(.never)
            let results = pages
            let settings = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : SettingsCategory.allCases.filter { $0.matchesDiscovery(query) }
            let matchedTopics = topics
            if results.isEmpty && settings.isEmpty && matchedTopics.isEmpty {
                AOMEmptyState("No matching tools", systemImage: "magnifyingglass",
                              message: "Try a task like screenshot, clipboard or audio, or browse all tools.") {
                    Button("Show All Tools") { query = ""; scope = .all }
                }
            } else {
                if !results.isEmpty {
                    AOMDirectoryGrid {
                        ForEach(results) { tab in AOMDirectoryRow(tab: tab) { appState.selectedMainTab = tab } }
                    }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("workspace.tools", ["count": results.count, "filtered": !query.isEmpty])
#endif
                }
                if !matchedTopics.isEmpty {
                    AOMSection(scope == .setup ? nil : "Setup Guide") {
                        ForEach(matchedTopics) { route in setupRow(route) }
                    }
                }
                if !settings.isEmpty {
                    AOMSection("Matching Settings") {
                        ForEach(settings) { category in
                            Button {
                                openSettings()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                    NotificationCenter.default.post(name: .aomShowSettingsCategory, object: category.rawValue)
                                }
                            } label: {
                                HStack {
                                    Label { Text("\(category.title) Settings") } icon: {
                                        AOMIconTile(identity: category.identity)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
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
        .onChange(of: query) { _, value in
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, scope.group != nil { scope = .all }
        }
    }

    /// Every page but this one.
    private var pages: [AOMMainTab] {
        scope == .setup ? [] : AOMFeatureSearch.results(query: query, group: scope.group).filter { $0 != .home }
    }

    /// The Setup Guide's topics: all of them in its scope, the matching ones
    /// under the tools while searching.
    private var topics: [AOMSetupRoute] {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return scope == .setup || searching ? AOMSetupRoute.matching(query) : []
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

    private func scopeButton(_ title: String, value: AOMDirectoryScope) -> some View {
        // 6.0: a segmented row of words — the selected one on a raised
        // plate, the rest plain (Linear's view tabs).
        Button {
            scope = value
            if value == .setup { searchFocused = true }
        } label: {
            Text(title).font(AOMFont.callout.weight(scope == value ? .semibold : .regular))
                .padding(.horizontal, AOMSpace.x2 + AOMSpace.x0_5).frame(height: 26)
                .foregroundStyle(scope == value ? AOMColor.text : AOMColor.textSecondary)
                .background(scope == value ? AOMColor.surface : Color.clear,
                            in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .overlay {
                    if scope == value {
                        RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                            .strokeBorder(AOMColor.hairline, lineWidth: 0.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(.aomSelected(scope == value))
    }
}

/// Two columns of directory rows in one card; every page fits at the minimum
/// window size.
struct AOMDirectoryGrid<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: 2),
                  alignment: .leading, spacing: AOMSpace.x1) { rows }
            .padding(AOMSpace.x2)
            .aomCard(padding: 0)
    }
}

/// A place or a utility: its icon tile, its name and what it is for.
struct AOMDirectoryRow: View {
    let identity: AOMIdentity
    let title: String
    let detail: String
    var keys: String?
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
        action = { open(link) }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x3) {
                AOMIconTile(identity: identity, size: AOMIcon.actionTile)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                    Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AOMSpace.x1)
                // 8.4 (design-8.4 R4): the shortcut is always shown, not on hover.
                if let keys { Text(keys).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide) }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail + AOMSpace.x3, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help(detail)
        .accessibilityLabel("Open \(title)")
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

    @MainActor static let all: [AOMUtilityLink] = [
        .init(id: "mirror", title: "Mirror", detail: "Camera and microphone before a meeting", symbol: "video.fill", tint: .green,
              target: .run { AOMMirror.shared.show() }),
        .init(id: "colorStudio", title: "Color Studio", detail: "Picked colors, formats and contrast", symbol: "paintpalette.fill", tint: .fuchsia,
              target: .run { AOMColorShelf.open() }),
        .init(id: "twoFactor", title: "2FA Codes", detail: "Two-factor codes after Touch ID", symbol: "lock.shield.fill", tint: .graphite,
              target: .run { AOMFileToolsLauncher.twoFactorCodes() }),
        .init(id: "convert", title: "Convert Media", detail: "Videos, sounds and images to other formats", symbol: "photo.fill.on.rectangle.fill", tint: .purple,
              target: .run { AOMFileToolsLauncher.convertMedia() }),
        .init(id: "cleaning", title: "Cleaning Mode", detail: "Locks the keys and blacks out the screen", symbol: "sparkles", tint: .sky,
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
              target: .settings("shortcuts"))
    ]
}
