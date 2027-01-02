import AOMCore
import AppKit
import ServiceManagement
import SwiftUI
import os

// MARK: - Catalog

enum AdvancedSheet: String, Identifiable {
    case gestures, shortcuts, permissions, backups, clipboardDetail, captureDetail, linkRules
    var title: String {
        switch self {
        case .gestures: "Automation Inputs"
        case .shortcuts: "Shortcut Recorder"
        case .permissions: "Permissions"
        case .backups: "Backups"
        case .clipboardDetail: "Clipboard Storage"
        case .captureDetail: "Capture Options"
        case .linkRules: "Link Rules"
        }
    }
}

@MainActor
enum SettingsCatalog {
    /// 8.3 (UI pass): the requirement is named only on a Mac that lacks it
    /// (it read "needs macOS 26" on macOS 26 and later too).
    static var launcherMaterialNote: String {
        if #available(macOS 26, *) { return "Frosted blur or Liquid Glass" }
        return "Liquid Glass needs macOS 26"
    }

    static func items(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        generalItems(sheet: sheet) + menuBarItems() + captureItems() + clipboardItems(sheet: sheet)
            + automationItems(sheet: sheet) + permissionItems(sheet: sheet)
            + aiItems() + dataItems(sheet: sheet) + aboutItems() + extraItems()
    }

    /// A search-only dashboard row cannot clear the query or change panes
    /// on its own. Click, Return and the context menu all use reveal().
    private static func destination(_ id: String, _ category: SettingsCategory, _ title: String,
                                    _ detail: String, _ keywords: [String], _ symbol: String) -> SettingItem {
        let label = SettingsDashboardResult(id: id, title: title, detail: detail, symbol: symbol)
        return SettingItem(id: id, category: category, title: title, subtitle: detail, keywords: keywords,
                           content: AnyView(label), group: groups[id], navigationOnly: true)
    }

    private static func aiItems() -> [SettingItem] {
        [
            destination("ai-providers", .ai, "AI Providers", "API keys and local models for Ask AI",
                        ["ai", "provider", "api key", "ollama", "claude", "openai", "인공지능", "모델", "키"], AOMSymbol.ask),
            destination("ai-provider-import", .ai, "Import Existing API Keys", "Copy supported keys from the login shell into Keychain",
                        ["shell", "import from shell", "api keys", "keychain", "환경 변수", "키 가져오기", "셸"], "square.and.arrow.down"),
            destination("ai-model", .ai, "Ask AI Model", "Model and effort for Ask AI in the launcher",
                        ["ask ai", "model", "effort", "launcher", "모델", "질문"], "text.bubble"),
            destination("ai-instructions", .ai, "AI Instructions", "Added to every question",
                        ["instructions", "prompt", "tone", "language", "지시", "프롬프트"], "text.quote"),
            destination("ai-records", .ai, "AI Records Access", "What a question may read (@mentions)",
                        ["records", "mentions", "@mac", "wiki", "privacy", "기록", "개인정보"], "lock.doc"),
            destination("ai-agents", .ai, "Agents in the Launcher", "How Claude Code and Codex work in Ask AI",
                        ["agent", "claude code", "codex", "cli", "에이전트"], "terminal"),
        ]
    }

    private static func item(_ id: String, _ category: SettingsCategory, _ title: String,
                             _ subtitle: String, _ keywords: [String], _ content: Content) -> SettingItem {
        SettingItem(id: id, category: category, title: title, subtitle: subtitle, keywords: keywords, content: content.view,
                    group: groups[id], stored: SettingKeys.special[id] ?? content.stored)
    }

    /// A row's view with what it stores, as the row itself knows.
    struct Content {
        let view: AnyView
        let stored: [SettingStored]
    }

    private static func made(_ view: some View) -> Content {
        Content(view: AnyView(view), stored: (view as? any SettingStoring)?.stored ?? [])
    }

    /// Groups inside each category, in display order of first appearance.
    /// Titles are sentence case like every section title (c.2).
    private static let groups: [String: String] = [
        "launchAtLogin": "Startup", "shortcutsUsed": "Startup",
        "appearance": "Theme", "theme": "Theme", "accentColor": "Theme",
        "translucentWindow": "Glass", "translucentLevel": "Glass",
        "contexts": "Contexts", "ownLoad": "Right now", "modules": "On and off", "moduleSettings": "Settings for each tool",
        "launcherTheme": "Launcher", "launcherInput": "Launcher", "launcherOpacity": "Launcher", "launcherMaterial": "Launcher",
        "launcherFavorites": "Launcher",
        "hud": "Feedback", "hudPosition": "Feedback", "hudSize": "Feedback", "hudScreen": "Feedback",
        "hudValues": "Feedback", "hudGestures": "Feedback", "hudCompleted": "Feedback",
        "dictation": "Dictation", "inputSourcesBadge": "Input Sources",
        "inputSourcesAtOnce": "Input Sources", "inputSourcesSwitch": "Input Sources", "inputSourcesRules": "Input Sources",
        "inputSourcesRemember": "Input Sources", "inputSourcesFallback": "Input Sources", "typingAutoFix": "Input Sources",
        "appKeys": "Apps from the Keyboard",
        "linkRules": "Links", "wholeFileNames": "Files", "finderPictures": "Files",
        // 7.28
        "windowDim": "Dimming", "presenter": "Presenting", "scratchpad": "Scratchpad",
        "soundOutputOrder": "Connections and Devices", "connectionAlerts": "Connections and Devices",
        // The window-tiling rows mirror the Window Tiling page and use its
        // row names, in boxes of 8 rows or fewer (e.2).
        "titleBarSnap": "Window Tiling", "titleBarSnapGrid": "Window Tiling", "titleBarSnapAlmost": "Window Tiling",
        "titleBarSnapNativeTiling": "Window Tiling", "titleBarSnapHotkeys": "Window Tiling",
        "titleBarSnapTooltip": "Window Tiling", "snapAssist": "Window Tiling", "stashWindows": "Stash and Reopen", "reopenClosed": "Stash and Reopen",
        "titleBarSnapHoldCancel": "Title-bar Gestures", "titleBarSnapSensitivity": "Title-bar Gestures",
        "titleBarSnapMotionPause": "Title-bar Gestures", "titleBarSnapTabs": "Title-bar Gestures",
        "titleBarSnapSuperAnywhere": "Title-bar Gestures",
        "spaceSwipe": "Dock & Menu Bar", "dockPinchQuit": "Dock & Menu Bar", "dockGestures": "Dock & Menu Bar",
        "dockDoublePinch": "Dock & Menu Bar", "appMenuGestures": "Dock & Menu Bar",
        "menuBarGestures": "Dock & Menu Bar", "menuBarScrollToTop": "Dock & Menu Bar",
        "mcButtons": "Mission Control", "missionControlGestures": "Mission Control",
        "groupByFolder": "Automation List",
        "captureFormat": "Screenshots", "captureQuality": "Screenshots", "showsCursor": "Screenshots",
        "windowShadow": "Screenshots", "playsSound": "Screenshots", "selfTimer": "Screenshots",
        "pixelSnap": "Selecting", "snapSelection": "Selecting", "captureParts": "Selecting", "freezeScreen": "Selecting",
        "crosshair": "Selecting", "magnifier": "Selecting",
        "captureUpload": "After Capture", "overlay": "After Capture", "ocrLineBreaks": "After Capture", "captureDetail": "After Capture",
        "historyCapacity": "History", "historyRetention": "History",
        "recordingFPS": "Recording", "recordingFormat": "Recording", "recordingAudio": "Recording",
        "recordingScaleTo1x": "Recording", "recordingHidesDesktopIcons": "Recording",
        "clickIndicators": "Recording Overlays", "recordingCursorHighlight": "Recording Overlays",
        "cameraOverlay": "Recording Overlays", "keystrokeOverlay": "Recording Overlays",
        "compressClipboard": "Images", "clipboardCompact": "Shelf", "clipboardCapture": "Shelf", "clipboardHides": "Shelf", "clipboardPreviews": "Shelf",
        "clipboardLinkCards": "Shelf",
        "clipboardQuickModifier": "Pasting", "clipboardPlainModifier": "Pasting",
        "clipboardStorage": "History",
        "gestures": "Automations", "conflictPalette": "Automations", "pointerEngine": "Pointer & Wheel", "forceTouchStageHysteresis": "Force Touch",
        "hyperKey": "Keyboard & Mouse", "keyRemaps": "Keyboard & Mouse", "reverseWheel": "Keyboard & Mouse", "buttonDrag": "Keyboard & Mouse", "mouseNavigationAssist": "Keyboard & Mouse",
        "launcherShortcut": "From Any App", "quickEntryShortcut": "From Any App",
        "launcherRows": "Launcher", "launcherHotkeys": "Launcher", "shortcutRecorder": "Screen Capture",
        "permissions": "Access", "privacySettings": "Access",
        "backups": "Backup & Restore", "reset": "Reset", "tutorial": "Help",
    ]

    private static func feedbackItems() -> [SettingItem] {
        let terms = ["feedback", "hud", "overlay", "오버레이", "알림"]

        func choice(_ id: String, _ title: String, _ detail: String, symbol: String, key: String,
                    variants: [(label: String, value: String)], fallback: KeyPath<HUDPreferences, String>,
                    words: [String] = []) -> SettingItem {
            item(id, .general, title, detail, terms + words,
                 made(HUDFeedbackChoiceRow(title: title, detail: detail, symbol: symbol, key: key,
                                             options: variants, fallback: fallback)))
        }
        func toggle(_ id: String, _ title: String, symbol: String, key: String, words: [String]) -> SettingItem {
            item(id, .general, title, "Available with All Feedback", terms + words,
                 made(HUDFeedbackKindRow(title: title, symbol: symbol, key: key)))
        }

        return [
            choice("hud", "On-screen feedback", "Affects AOM only. macOS feedback is unchanged.",
                   symbol: "rectangle.on.rectangle", key: HUDPreferences.modeKey,
                   variants: HUDFeedbackMode.allCases.map { ($0.title, $0.rawValue) }, fallback: \.mode.rawValue,
                   words: ["notifications", "failures", "errors", "off", "실패"]),
            choice("hudPosition", "Feedback position", "Uses the top of the display if the AOM menu item is hidden.",
                   symbol: "rectangle.topthird.inset.filled", key: HUDPreferences.positionKey,
                   variants: HUDPlacement.allCases.map { ($0.title, $0.rawValue) }, fallback: \.placement.rawValue,
                   words: ["menu bar", "notch", "노치", "위치"]),
            choice("hudSize", "Feedback size", "", symbol: "arrow.up.left.and.arrow.down.right", key: HUDPreferences.sizeKey,
                   variants: HUDSize.allCases.map { ($0.title, $0.rawValue) }, fallback: \.size.rawValue,
                   words: ["compact", "크기"]),
            choice("hudScreen", "Display for feedback", "", symbol: "display.2", key: HUDPreferences.screenKey,
                   variants: HUDScreenTarget.allCases.map { ($0.title, $0.rawValue) }, fallback: \.screen.rawValue,
                   words: ["screen", "cursor", "pointer", "화면"]),
            toggle("hudValues", "Volume and brightness changes", symbol: "speaker.wave.2", key: HUDPreferences.valueKey,
                   words: ["volume", "brightness", "볼륨", "밝기"]),
            toggle("hudGestures", "Gesture hints", symbol: "hand.draw", key: HUDPreferences.gestureKey,
                   words: ["gesture", "제스처"]),
            toggle("hudCompleted", "Completed actions", symbol: "checkmark.circle", key: HUDPreferences.completedKey,
                   words: ["success", "completed", "완료"])
        ]
    }

    private static func generalItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            // 7.36 (§14): the window in each appearance, chosen by looking.
            // 7.68 (redesign P2): one row; the samples open on request.
            // 9.0-g: these open the Appearance page, with the theme's numbers.
            item("appearance", .appearance, "Appearance", "Match the system or choose a theme", AppearanceSampleRow.keywords, made(AppearanceSampleRow())),
            item("theme", .appearance, "Theme", "Surface hue and contrast, previewed in Light and Dark", AOMThemeSettingsRow.keywords, made(AOMThemeSettingsRow())),
            // 6.5: the main window as one glass sheet over the desktop (Raycast).
            item("translucentWindow", .appearance, "Translucent window", "Let the desktop show through the main window", ["투명", "반투명", "유리", "glass", "vibrancy", "translucent", "raycast"], made(VStack(spacing: 0) { HubToggleRow(icon: "square.on.square.dashed", tint: .indigo, title: "Translucent window", subtitle: "The desktop's color shows through the main window", key: AOMTranslucency.defaultsKey, fallback: AOMTranslucency.defaultOn); GlassSolidNote(setting: .window) })),
            // 7.8 (Codex WIN-01): how much of the desktop comes through.
            item("translucentLevel", .appearance, "Window glass", "How much of the desktop shows through the main window", ["투명도", "유리", "glass", "opacity", "투명", "clear", "subtle"], made(VStack(spacing: 0) { HubChoiceRow(icon: "circle.lefthalf.striped.horizontal", tint: .indigo, title: "Window glass", subtitle: "Subtle shows a little of the desktop; Clear shows the most", key: AOMTranslucency.levelKey, fallback: AOMTranslucency.Level.balanced.rawValue, options: AOMTranslucency.Level.allCases.map { ($0.title, $0.rawValue) }); GlassSolidNote(setting: .level) })),
            item("accentColor", .appearance, "Highlight color", "Accent for buttons and selections", ["색", "컬러", "accent"], made(AccentColorRow())),
            item("launchAtLogin", .general, "Launch at login", "Start automatically at login", ["Start", "로그인", "부팅", "startup"], made(LaunchAtLoginRow())),
            // 9.3 (U8): on the first page, as a key that does two things is found by accident otherwise.
            item("shortcutsUsed", .general, "Shortcuts", "How many are set, and which do more than one thing", ["conflict", "overlap", "hotkey", "keyboard", "충돌", "겹침", "단축키"], made(AOMKeyOverlapsRow())),
            // 7.8: the launcher's theme (Raycast), opacity and material.
            item("launcherFavorites", .general, "Launcher favorites", "Reorder or remove saved apps and commands",
                 ["favorites", "favourites", "pins", "star", "즐겨찾기", "런처", "런치바", "고정", "순서", "해제"],
                 made(LauncherFavoritesRow())),
            item("launcherTheme", .general, "Launcher theme", "Colors for the launcher", ["theme", "테마", "런처", "launcher", "raycast", "dark", "light", "midnight", "ocean", "다크", "라이트"], made(LauncherThemeRow())),
            // 9.5.9: it was on since 6.8 and could be turned off only in Terminal.
            item("launcherInput", .general, "Type in English in the launcher", "The launcher opens in English and gives your input source back", ["input source", "입력 소스", "한영", "한/영", "한글", "영어", "런처", "런치바", "launcher", "english", "korean", "ime", "keyboard"], made(HubToggleRow(icon: "character.cursor.ibeam", tint: .indigo, title: "Type in English in the launcher", subtitle: "Your input source comes back when it closes", key: PaletteInputSource.defaultsKey, fallback: true))),
            item("launcherOpacity", .general, "Launcher opacity", "How much of the theme color lies over the blurred desktop", ["투명도", "불투명도", "opacity", "transparency", "런처", "launcher", "blur", "블러"], made(HubSliderRow(icon: "square.lefthalf.filled", tint: .indigo, title: "Launcher opacity", subtitle: "Lower shows more of the desktop behind", key: AOMLauncherAppearance.opacityKey, fallback: AOMLauncherAppearance.defaultOpacity, range: AOMLauncherAppearance.opacityRange, step: 0.02, percent: true))),
            item("launcherMaterial", .general, "Launcher material", "Frosted blur or Liquid Glass", ["glass", "liquid glass", "frosted", "blur", "유리", "블러", "런처", "launcher"], made(HubChoiceRow(icon: "drop.halffull", tint: .indigo, title: "Launcher material", subtitle: Self.launcherMaterialNote, key: AOMLauncherAppearance.materialKey, fallback: AOMLauncherMaterial.frosted.rawValue, options: AOMLauncherMaterial.allCases.map { ($0.title, $0.rawValue) }))),
        ] + feedbackItems() + [
            // 9.18 (AOM-UX-05): what AOM itself asks of the Mac.
            item("ownLoad", .modules, "What AOM is doing", "Its share of this Mac and which parts work now", AOMOwnLoadRows.keywords, made(AOMOwnLoadRows())),
            // 7.3: module switches.
            item("modules", .modules, "Modules", "Turn off the parts of AOM you don't use", ["module", "모듈", "끄기", "켜기", "off", "on", "files", "folder rules", "text actions", "focus", "mic", "input source", "ruler", "click hints", "성능", "performance"], made(AOMModuleSwitchesRows())),
            item("moduleSettings", .modules, "Tool settings", "Open the settings of each tool", AOMModuleSettingsLinks.keywords, made(AOMModuleSettingsLinks())),
            item("contexts", .contexts, "Contexts", "Class, Build and Everyday, and what turns each on", AOMContextSettingsRows.keywords, made(AOMContextSettingsRows())),
            // Per-app input sources (Input Source Pro parity).
            item("dictation", .input, "Dictation", "Speak into the focused field using on-device recognition", ["voice", "microphone", "받아쓰기"], made(DictationSettingsView())),
            // 7.28 (DeepSeek roadmap-16): dimming, presenting, the scratchpad, connections.
            item("windowDim", .general, "Dim behind the front window", "Everything but the window you're in gets darker", ["hazeover", "dim", "focus", "창 딤", "어둡게", "집중"], made(WindowDimSettingsView())),
            item("presenter", .general, "Presenting", "Draw on screen, spotlight or highlight the pointer", ["presentify", "draw", "annotate", "spotlight", "pointer", "발표", "필기", "스포트라이트", "keystrokes", "keys", "누른 키"], made(PresenterSettingsView())),
            item("scratchpad", .general, "Scratchpad", "Notes at the edge of the screen", ["sidenotes", "notes", "memo", "scratch", "메모", "스크래치"], made(ScratchpadSettingsView())),
            item("soundOutputOrder", .general, SoundOutputOrderRow.title, SoundOutputOrderRow.detail, ["sound", "audio", "output", "speaker", "airpods", "headphones", "소리", "출력", "스피커", "에어팟", "이어폰", "우선순위", "순서", "모니터"], made(SoundOutputOrderRow())),
            item("connectionAlerts", .general, "Connections and devices", "New-connection alerts, Bluetooth batteries, 2FA codes and linked items", ["little snitch", "firewall", "airbuddy", "battery", "2fa", "totp", "hookmark", "방화벽", "배터리", "인증"], made(ConnectionAlertsSettingsView())),
            item("inputSourcesAtOnce", .input, QuickInputSwitchRow.title, QuickInputSwitchRow.detail, ["input source", "입력 소스", "한영", "한/영", "한영 전환", "씹힘", "캡스락", "caps lock", "korean", "english", "right command", "오른쪽 커맨드"], made(QuickInputSwitchRow())),
            item("appKeys", .input, AppKeysRow.title, AppKeysRow.detail, ["rcmd", "right command", "오른쪽 커맨드", "앱 열기", "앱 전환", "letter", "글자", "switch app", "카카오톡", "launch"], made(AppKeysRow())),
            item("inputSourcesBadge", .input, "Show the input source when it changes", "A 한 or A badge beside the cursor", ["input source", "입력 소스", "한영", "한/영", "badge", "배지", "indicator", "표시", "cursor", "커서", "input source pro", "showyedge"], made(InputSourcesBadgeRow())),
            item("inputSourcesSwitch", .input, "Switch input sources by app", "Each app types in the input source you choose", ["input source", "입력 소스", "한영", "한/영", "한글", "영어", "korean", "english", "keyboard", "자판", "input source pro"], made(InputSourcesSwitchRow())),
            item("inputSourcesRules", .input, "Apps and their input sources", "Terminal in English, KakaoTalk in Korean", ["input source", "입력 소스", "한영", "terminal", "터미널", "kakaotalk", "카카오톡", "app", "앱"], made(InputSourcesRulesRows())),
            item("inputSourcesRemember", .input, "Remember in other apps", "Apps without a rule get back the input source they used last", ["remember", "기억", "input source", "입력 소스", "한영"], made(InputSourcesRememberRow())),
            item("typingAutoFix", .input, "Fix Korean typed in English", "dkssud becomes 안녕 as you press Space", ["한영 자동", "자동 변환", "오타", "dkssud", "korean", "english", "layout", "typing", "input source", "입력 소스"], made(TypingAutoFixRow())),
            item("inputSourcesFallback", .input, "Other apps", "The input source for apps without a rule", ["default", "기본", "input source", "입력 소스", "한영"], made(InputSourcesFallbackRow())),
            // Link rules (Velja/Choosy): which browser opens which link, tracking parameters removed.
            item("finderPictures", .general, FinderPicturesRow.title, FinderPicturesRow.detail, ["finder", "paste", "image", "picture", "clipboard", "파인더", "그림", "붙여넣기", "이미지", "파일로"], made(FinderPicturesRow())),
            item("wholeFileNames", .general, WholeFileNamesRow.title, WholeFileNamesRow.detail, ["korean", "한글", "파일 이름", "자소", "깨짐", "ㅎㅏㄴ", "nfc", "nfd", "windows", "윈도우", "zip", "압축"], made(WholeFileNamesRow())),
            item("linkRules", .general, "Link rules", "Open links in the browser you choose and remove tracking parameters", ["link", "링크", "browser", "브라우저", "default browser", "기본 브라우저", "safari", "chrome", "utm", "fbclid", "tracking", "추적", "velja", "choosy", "router", "라우터"], made(HubActionRow(icon: "arrow.triangle.branch", tint: .blue, title: "Link rules", subtitle: "Open links in the browser you choose, without tracking parameters") {
                Button("Edit Link Rules…") { sheet.wrappedValue = .linkRules }
            })),
            // Window tiling: the Window Tiling page's row names. Words of the
            // old titles stay searchable as keywords ("title-bar", "snap").
            item("titleBarSnap", .windows, "Swipe to snap", "Swipe two fingers on a title bar to snap the window", ["snap", "swish", "스냅", "창", "트랙패드", "trackpad", "title-bar"], made(HubToggleRow(icon: "hand.draw", tint: .indigo, title: "Swipe to snap", subtitle: "Swipe two fingers on a title bar to snap the window", key: TitleBarWindowSnap.enabledKey, fallback: false))),
            item("titleBarSnapGrid", .windows, "Grid", "2 × 2 halves and quarters, 3 × 2 thirds and sixths, or 3 × 3 ninths", ["grid", "thirds", "sixths", "ninths", "3분할", "삼분할", "6분할", "9분할", "격자", "그리드", "swish", "스냅", "title-bar", "snap"], made(SnapOptionRow { HubChoiceRow(icon: "square.grid.3x3", tint: .indigo, title: "Grid", subtitle: "2 × 2 keeps halves and quarters only", key: TitleBarWindowSnap.gridKey, fallback: TitleBarWindowSnap.grid().rawValue, options: SwishSnap.Grid.allCases.map { (label: $0.rawValue.replacingOccurrences(of: "x", with: " × "), value: $0.rawValue) }) })),
            item("titleBarSnapAlmost", .windows, "Almost maximize", "Swipe up to fill almost the whole screen; swipe up again to maximize", ["almost", "maximize", "최대화", "거의", "여백", "swish", "스냅"], made(SnapOptionRow { HubToggleRow(icon: "arrow.up.left.and.arrow.down.right", tint: .indigo, title: "Almost maximize", subtitle: "Swipe up again to maximize", key: TitleBarWindowSnap.almostKey, fallback: false) })),
            item("titleBarSnapNativeTiling", .windows, "Native window tiling", "Halves, quarters and Fill use macOS's own tiling where the app offers Window › Move & Resize (macOS 15 or later); other places use AOM's engine", ["native", "tiling", "타일링", "창 타일링", "네이티브", "기본", "macos", "move & resize", "이동 및 크기 조절", "fill", "채우기", "swish", "스냅"], made(HubToggleRow(icon: "rectangle.split.2x2", tint: .indigo, title: "Native window tiling", subtitle: "Use macOS tiling for halves, quarters and Fill", key: TitleBarWindowSnap.nativeTilingKey, fallback: false))),
            item("titleBarSnapHotkeys", .windows, "Keyboard shortcuts", "⌃⌥ with the arrows, WASD, IJKL, HJKL or ,AOE moves the front window like a swipe; add ⌘ for the display that way or ⇧ for the 3 × 2 grid", ["hotkey", "keyboard", "shortcut", "단축키", "키보드", "arrows", "화살표", "wasd", "ijkl", "hjkl", ",aoe", "aoe", "dvorak", "드보락", "swish", "스냅", "snap"], made(SnapOptionRow { HubChoiceRow(icon: "keyboard", tint: .indigo, title: "Keyboard shortcuts", subtitle: "⌃⌥ and four keys swipe the front window", key: TitleBarWindowSnap.hotkeysKey, fallback: SwishSnap.HotkeyScheme.off.rawValue, options: [("Off", "off"), ("⌃⌥ Arrows", "arrows"), ("⌃⌥ WASD", "wasd"), ("⌃⌥ IJKL", "ijkl"), ("⌃⌥ HJKL", "hjkl"), ("⌃⌥ ,AOE", SwishSnap.HotkeyScheme.dvorak.rawValue)]) })),
            item("titleBarSnapTooltip", .windows, "Gesture tooltip", "Name where the window goes beside the pointer while you swipe", ["tooltip", "툴팁", "label", "이름", "pointer", "포인터", "preview", "미리보기", "swish", "스냅"], made(HubToggleRow(icon: "text.bubble", tint: .indigo, title: "Gesture tooltip", subtitle: "Name where the window goes beside the pointer", key: TitleBarWindowSnap.tooltipKey, fallback: true))),
            item("snapAssist", .windows, "Fill the other side", "The other windows show beside one you snap; click one to put it there", ["snap assist", "스냅 어시스트", "나머지", "반쪽", "half", "split", "분할", "tiling", "창"], made(HubToggleRow(icon: "rectangle.righthalf.inset.filled.arrow.right", tint: .blue, title: "Fill the other side", subtitle: "The other windows show beside one you snap; click one to put it there", key: EverydaySettings.snapAssistKey, fallback: false))),
            item("titleBarSnapHoldCancel", .windows, "Hold still to cancel", "Seconds of resting fingers that cancel a title-bar, top-bar or Dock gesture (0 = off)", ["cancel", "취소", "hold", "가만히", "swish", "2초"], made(HubSliderRow(icon: "hand.raised", tint: .indigo, title: "Hold still to cancel", subtitle: "Seconds of resting fingers (0 = off)", key: TitleBarWindowSnap.holdCancelKey, fallback: TitleBarWindowSnap.holdCancelDefault, range: 0...3, step: 0.5, percent: false))),
            item("titleBarSnapSensitivity", .windows, "Swipe sensitivity", "How little travel starts a title-bar swipe (1 = 3.3.1, higher reacts sooner)", ["sensitivity", "민감도", "반응", "속도", "swish", "스냅", "snap"], made(SnapOptionRow { HubSliderRow(icon: "speedometer", tint: .indigo, title: "Swipe sensitivity", subtitle: "Higher reacts after less travel", key: TitleBarWindowSnap.sensitivityKey, fallback: TitleBarWindowSnap.sensitivityDefault, range: 0.5...2, step: 0.05, percent: false, decimals: 2) })),
            item("titleBarSnapMotionPause", .windows, "Multi-motion pause", "Rest briefly on a swipe or pinch, then move again to start another gesture without lifting (0 = off)", ["multi", "motion", "pause", "chain", "멀티", "연속", "제스처", "멈춤", "쉬기", "swish", "스냅"], made(SnapOptionRow { HubSliderRow(icon: "pause.circle", tint: .indigo, title: "Multi-motion pause", subtitle: "Seconds of rest before the next gesture (0 = off)", key: TitleBarWindowSnap.motionPauseKey, fallback: TitleBarWindowSnap.motionPauseDefault, range: 0...1, step: 0.25, percent: false, decimals: 2) })),
            item("titleBarSnapTabs", .windows, "Tab gestures", "Pinch in on a tab to close it; tap and hold a native or Safari tab, then lift, to move it to a new window", ["tab", "tabs", "탭", "탭 닫기", "close tab", "detach", "분리", "새 윈도우", "새 창", "new window", "safari", "finder", "swish", "스냅"], made(SnapOptionRow { HubToggleRow(icon: "square.on.square", tint: .indigo, title: "Tab gestures", subtitle: "Pinch in to close a tab; tap and hold to move it to a new window", key: TitleBarWindowSnap.tabGesturesKey, fallback: true) })),
            item("titleBarSnapSuperAnywhere", .windows, "Super key: whole window", "Hold the Super key to start window gestures anywhere on a window, not only its title bar", ["super", "modifier", "보조 키", "수정자", "fn", "globe", "지구본", "anywhere", "어디서나", "창 전체", "swish", "스냅"], made(HubToggleRow(icon: "macwindow", tint: .indigo, title: "Super key: whole window", subtitle: "Hold Super to start gestures anywhere on a window", key: TitleBarWindowSnap.superAnywhereKey, fallback: false))),
            item("stashWindows", .windows, StashWindowsRow.title, StashWindowsRow.detail, ["stash", "hide window", "edge", "side", "숨기기", "가장자리", "옆", "치우기", "창"], made(StashWindowsRow())),
            item("reopenClosed", .windows, ReopenClosedRow.title, ReopenClosedRow.detail, ["reopen", "undo close", "closed", "다시 열기", "닫은 창", "되살리기", "복구", "window", "app"], made(ReopenClosedRow())),
            item("spaceSwipe", .windows, "Top-bar Space swipe", "Two fingers at the top of the screen switch Spaces", ["space", "스페이스", "화면"], made(HubToggleRow(icon: "rectangle.split.2x1", tint: .blue, title: "Top-bar Space swipe", subtitle: "Two fingers at the top of the screen switch Spaces", key: "AOMTopBarSpaceSwipe", fallback: true))),
            item("dockPinchQuit", .windows, "Dock pinch to quit", "Pinch in on a Dock icon to quit that app", ["dock", "독", "핀치"], made(HubToggleRow(icon: "dock.rectangle", tint: .pink, title: "Dock pinch to quit", subtitle: "Pinch in on a Dock icon to quit that app", key: "AOMDockPinchQuit", fallback: true))),
            item("dockGestures", .windows, "Dock gestures", "Two fingers on a Dock icon: tap and hold to activate, swipe sideways through windows, down to minimize, up to unminimize, double tap to hide, pinch out for a new window", ["dock", "독", "swish", "minimize", "최소화", "hide", "숨기기", "window", "창"], made(HubToggleRow(icon: "dock.arrow.up.rectangle", tint: .pink, title: "Dock gestures", subtitle: "Swipe, tap and hold, double tap or pinch out on a Dock icon", key: TrackpadUtilityGestures.dockGesturesKey, fallback: true))),
            item("dockDoublePinch", .windows, "Dock: pinch twice", "Pinch in twice on a Dock icon to minimize all of its windows, out twice to bring them back", ["dock", "독", "pinch", "핀치", "twice", "두 번", "minimize", "최소화", "swish"], made(HubToggleRow(icon: "dock.arrow.down.rectangle", tint: .pink, title: "Dock: pinch twice", subtitle: "Pinch in twice to minimize an app's windows, out twice to bring them back", key: TrackpadUtilityGestures.dockDoublePinchKey, fallback: true))),
            item("appMenuGestures", .windows, "Dock gestures on the app's menu", "The Dock gestures also work on the front app's own menu, its name next to the Apple menu", ["dock", "독", "app menu", "앱 메뉴", "menu bar", "메뉴 막대", "메뉴바", "swish"], made(HubToggleRow(icon: "menubar.arrow.up.rectangle", tint: .pink, title: "Dock gestures on the app's menu", subtitle: "Use the Dock gestures on the front app's name in the menu bar", key: TrackpadUtilityGestures.appMenuGesturesKey, fallback: false))),
            item("menuBarGestures", .windows, "Menu-bar gestures", "Two fingers at the top of the screen: tap and hold for the window switcher or to switch apps, double tap to unsnap, swipe down to minimize all, up to bring them back, ⌘ swipe to move snapped windows to another display", ["menu bar", "메뉴 막대", "메뉴바", "swish", "minimize", "최소화", "unsnap", "앱 전환", "app switch"], made(HubToggleRow(icon: "menubar.rectangle", tint: .blue, title: "Menu-bar gestures", subtitle: "Tap and hold, double tap, swipe up or down at the top of the screen", key: TrackpadUtilityGestures.menuBarGesturesKey, fallback: true))),
            item("menuBarScrollToTop", .windows, "Menu bar: tap to scroll to the top", "A two-finger tap on the empty part of the menu bar scrolls the front window to the top", ["scroll", "스크롤", "top", "맨 위", "위로", "menu bar", "메뉴 막대", "메뉴바", "tap", "탭", "swish"], made(HubToggleRow(icon: "arrow.up.to.line", tint: .blue, title: "Menu bar: tap to scroll to the top", subtitle: "A two-finger tap on the empty menu bar scrolls the front window up", key: TrackpadUtilityGestures.menuBarScrollToTopKey, fallback: false))),
            item("mcButtons", .windows, "Close buttons in Mission Control", "A close button on every Mission Control tile", ["mission", "미션컨트롤", "미션 컨트롤"], made(HubToggleRow(icon: "rectangle.on.rectangle", tint: .teal, title: "Close buttons in Mission Control", subtitle: MissionControlOverlayService.otherAppHandlesMissionControl() ? "Mission Control Plus is running, so AOM leaves Mission Control to it" : "Close windows straight from Mission Control", key: "AOMMissionControlButtons", fallback: true))),
            item("missionControlGestures", .windows, "Mission Control gestures", "In Mission Control and App Exposé, pinch in on a window to close it (twice: quit its app), swipe down to minimize it", ["mission", "미션 컨트롤", "미션컨트롤", "exposé", "expose", "앱 엑스포제", "close", "닫기", "minimize", "최소화", "swish"], made(HubToggleRow(icon: "rectangle.3.group", tint: .teal, title: "Mission Control gestures", subtitle: "Pinch in on a window to close it, swipe down to minimize it", key: TrackpadUtilityGestures.missionControlGesturesKey, fallback: false))),
            item("groupByFolder", .automation, "Group triggers by folder", "Organize gestures into folders", ["폴더", "그룹", "정렬"], made(HubToggleRow(icon: "folder", tint: .orange, title: "Group triggers by folder", subtitle: "Organize gestures into folders", key: "AOMGroupTriggersByFolder", fallback: false))),
        ]
    }

    private static func captureItems() -> [SettingItem] {
        let formats = CaptureFormat.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        let crosshairs = CrosshairMode.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        let audio = RecordingAudioSource.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        return [
            item("captureFormat", .capture, "Image format", "PNG is lossless; JPEG and HEIC use less space", ["포맷", "png", "jpeg", "heic"], made(HubChoiceRow(icon: "doc", tint: .blue, title: "Image format", subtitle: "PNG is lossless; JPEG and HEIC use less space", key: "AOMCaptureFormat", fallback: CaptureFormat.png.rawValue, options: formats, width: 120))),
            item("captureQuality", .capture, "Image quality", "Higher quality produces larger files", ["품질", "quality", "압축"], made(HubSliderRow(icon: "slider.horizontal.3", tint: .indigo, title: "Image quality", subtitle: "Higher quality produces larger files", key: "AOMCaptureQuality", fallback: 0.9, range: 0.3...1.0, step: 0.05, percent: true))),
            item("showsCursor", .capture, "Show cursor", "Include the pointer in captures", ["커서", "포인터"], made(HubToggleRow(icon: "cursorarrow", tint: .teal, title: "Show cursor", subtitle: "", key: "AOMCaptureShowsCursor", fallback: false))),
            item("windowShadow", .capture, "Window shadow", "Keep window shadows", ["그림자", "shadow"], made(HubToggleRow(icon: "macwindow", tint: .purple, title: "Window shadow", subtitle: "", key: "AOMCaptureWindowShadow", fallback: true))),
            item("pixelSnap", .capture, "Pixel snap", "Align selections to pixels", ["픽셀", "정렬"], made(HubToggleRow(icon: "square.grid.2x2", tint: .gray, title: "Pixel snap", subtitle: "Align selections to pixels", key: "AOMCapturePixelSnap", fallback: true))),
            item("snapSelection", .capture, "Snap selection to windows", "Edges stick to window and screen edges; hold ⌃ to place freely", ["스냅", "창", "가장자리", "snap"], made(HubToggleRow(icon: "rectangle.dashed", tint: .blue, title: "Snap selection to windows", subtitle: "Edges stick to window and screen edges; hold ⌃ to place freely", key: "AOMCaptureSnapSelection", fallback: true))),
            item("captureParts", .capture, "Capture one part of a window", "Press ⇥ while selecting to pick a button, a list or a picture", ["part", "element", "button", "단추", "버튼", "부분", "요소", "캡처"], made(HubToggleRow(icon: "cursorarrow.and.square.on.square.dashed", tint: .orange, title: "Capture one part of a window", subtitle: "Press ⇥ while selecting to pick a button, a list or a picture", key: "AOMCapturePicksParts", fallback: true))),
            item("freezeScreen", .capture, "Freeze screen", "Freeze the screen while selecting", ["고정", "freeze"], made(HubToggleRow(icon: "snowflake", tint: .cyan, title: "Freeze screen", subtitle: "", key: "AOMCaptureFreezeScreen", fallback: false))),
            item("crosshair", .capture, "Crosshair mode", "Guides for selecting a region", ["십자", "가이드"], made(HubChoiceRow(icon: "plus.viewfinder", tint: .indigo, title: "Crosshair mode", subtitle: "Guides for selecting a region", key: "AOMCaptureCrosshairMode", fallback: CrosshairMode.always.rawValue, options: crosshairs, width: 200))),
            item("magnifier", .capture, "Show magnifier", "Show a magnifier beside the pointer", ["돋보기", "확대"], made(HubToggleRow(icon: "magnifyingglass", tint: .teal, title: "Show magnifier", subtitle: "Hold Shift to show the pixel magnifier", key: "AOMCaptureShowsMagnifier", fallback: false))),
            item("playsSound", .capture, "Play sound", "Play a sound when capturing", ["소리", "사운드"], made(HubToggleRow(icon: "speaker.wave.2", tint: .green, title: "Play sound", subtitle: "", key: "AOMCapturePlaysSound", fallback: true))),
            item("selfTimer", .capture, "Delay every capture", "Delay before each capture", ["타이머", "지연", "딜레이"], made(HubIntChoiceRow(icon: "timer.circle", tint: .orange, title: "Delay every capture", subtitle: "", key: "AOMCaptureSelfTimer", fallback: 0, options: [("Off", 0), ("3 s", 3), ("5 s", 5), ("10 s", 10)], width: 100))),
            item("historyCapacity", .capture, "History capacity", "How many captures the history keeps. Kept ones don’t count.", ["히스토리", "개수"], made(HubIntChoiceRow(icon: "tray.full", tint: .brown, title: "History capacity", subtitle: "How many captures the history keeps. Kept ones don’t count.", key: "AOMCaptureHistoryCapacity", fallback: 40, options: CaptureHistoryChoices.capacities, width: 110, apply: { CaptureHistory.shared.applyRetention() }))),
            item("historyRetention", .capture, "Keep history for", "How long to keep captures", ["보관", "기간"], made(HubIntChoiceRow(icon: "calendar", tint: .brown, title: "Keep history for", subtitle: "", key: CaptureSettings.PreferenceKey.historyRetentionDays, fallback: 30, options: CaptureHistoryChoices.retention, width: 130, apply: { CaptureHistory.shared.applyRetention() }))),
            item("recordingFPS", .capture, "Recording frame rate", "Lower frame rates use less space", ["녹화", "fps"], made(HubIntChoiceRow(icon: "speedometer", tint: .indigo, title: "Recording frame rate", subtitle: "Lower frame rates use less space", key: "AOMCaptureRecordingFPS", fallback: 30, options: [("15 fps", 15), ("30 fps", 30), ("60 fps", 60)], width: 110))),
            item("recordingFormat", .capture, "Recording format", "GIF does not include audio", ["녹화", "gif", "mp4"], made(HubChoiceRow(icon: "film", tint: .blue, title: "Recording format", subtitle: "GIF does not include audio", key: CaptureSettings.PreferenceKey.recordingOutputFormat, fallback: "mp4", options: [("MP4", "mp4"), ("GIF", "gif")], width: 110))),
            item("recordingAudio", .capture, "Audio source", "System audio, microphone, or both", ["오디오", "마이크", "소리"], made(HubChoiceRow(icon: "speaker.wave.2.fill", tint: .blue, title: "Audio source", subtitle: "", key: "AOMCaptureRecordingAudioSource", fallback: RecordingAudioSource.off.rawValue, options: audio, width: 190))),
            item("recordingScaleTo1x", .capture, "Scale Retina videos to 1x", "Half the width and height on Retina displays; smaller files", ["retina", "레티나", "1x", "scale", "크기", "해상도", "resolution", "파일 크기", "녹화", "recording"], made(HubToggleRow(icon: "arrow.down.right.and.arrow.up.left", tint: .blue, title: "Scale Retina videos to 1x", subtitle: "Half the width and height on Retina displays; smaller files", key: CaptureSettings.RecordingKey.scalesTo1x, fallback: false))),
            item("recordingHidesDesktopIcons", .capture, "Hide desktop icons while recording", "Restarts Finder when a recording starts and ends; if AOM quits unexpectedly, the icons come back at the next launch", ["desktop", "데스크탑", "바탕화면", "icons", "아이콘", "hide", "숨기기", "finder", "녹화", "recording"], made(HubToggleRow(icon: "eye.slash", tint: .gray, title: "Hide desktop icons while recording", subtitle: "Restarts Finder when a recording starts and ends", key: CaptureSettings.RecordingKey.hidesDesktopIcons, fallback: false))),
            item("clickIndicators", .capture, "Show mouse clicks", "Highlight clicks in recordings", ["클릭", "마우스"], made(HubToggleRow(icon: "cursorarrow.click.2", tint: .orange, title: "Show mouse clicks", subtitle: "Highlight clicks in recordings", key: "AOMCaptureRecordingClickIndicators", fallback: false))),
            item("recordingCursorHighlight", .capture, "Highlight cursor", "A soft circle around the pointer in the saved video", ["cursor", "커서", "highlight", "강조", "하이라이트", "pointer", "포인터", "녹화", "recording"], made(HubToggleRow(icon: "cursorarrow.rays", tint: .yellow, title: "Highlight cursor", subtitle: "A soft circle around the pointer in the saved video", key: CaptureSettings.RecordingKey.cursorHighlight, fallback: false))),
            item("cameraOverlay", .capture, "Camera overlay", "Save an editable camera layer", ["카메라", "얼굴"], made(HubToggleRow(icon: "video.fill", tint: .green, title: "Camera overlay", subtitle: "Save an editable camera layer", key: CaptureSettings.PreferenceKey.recordingCameraOverlay, fallback: false))),
            item("keystrokeOverlay", .capture, "Show keystrokes", "Display keystrokes in recordings", ["키보드", "단축키", "녹화", "키스트로크"], made(HubToggleRow(icon: "keyboard", tint: .purple, title: "Show keystrokes", subtitle: "", key: CaptureSettings.PreferenceKey.recordingKeystrokeOverlay, fallback: false))),
            item("overlay", .capture, "Floating overlay", "Show a preview after capturing", ["오버레이", "미리보기"], made(HubToggleRow(icon: "rectangle.on.rectangle.angled", tint: .purple, title: "Floating overlay", subtitle: "Show a preview after capturing", key: "AOMCaptureOverlayEnabled", fallback: true))),
            item("captureUpload", .capture, "Upload screenshots", "Copy a share link after capture", ["upload", "share", "업로드"], made(CaptureUploadSettingsRow())),
            item("ocrLineBreaks", .capture, "Keep OCR line breaks", "Preserve line breaks in recognized text", ["ocr", "텍스트"], made(HubToggleRow(icon: "text.viewfinder", tint: .teal, title: "Keep OCR line breaks", subtitle: "", key: "AOMOCRKeepsLineBreaks", fallback: true))),
            item("captureDetail", .capture, "All capture options", "Quick Access, save location, file names, text recognition and shortcuts",
                 ["quick access", "저장", "위치", "파일", "이름", "ocr", "언어", "after capture", "단축키", "오버레이"],
                 made(HubActionRow(icon: "ellipsis.circle", tint: .gray, title: "All capture options",
                                      subtitle: "Quick Access, save location, file names, text recognition and shortcuts") {
                Button("Show Capture Options") { NotificationCenter.default.post(name: .aomOpenCaptureOptions, object: nil) }
            })),
        ]
    }

    private static func clipboardItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("compressClipboard", .clipboard, "Compress images", "Shrink large images copied to the clipboard", ["compression", "압축"], made(CompressionSettingsView())),
            item("clipboardCompact", .clipboard, "Compact shelf", "Use a smaller clipboard shelf", ["컴팩트", "선반", "shelf"], made(ClipboardPreferenceRow(icon: "rectangle.compress.vertical", tint: .blue, title: "Compact shelf", subtitle: "", keyPath: \.compact))),
            item("clipboardHides", .clipboard, "Hide contents", "Lists say what an item is, not what it says", ["숨김", "가리기", "화면 공유", "내용", "privacy", "blur"], made(ClipboardPreferenceRow(icon: "eye.slash", tint: .purple, title: "Hide contents", subtitle: "Lists say what an item is, not what it says", keyPath: \.hidesContents))),
            item("clipboardCapture", .clipboard, "Visible in screen capture", "Include clipboard windows in screen sharing", ["캡처", "공유", "녹화"], made(ClipboardPreferenceRow(icon: "eye", tint: .purple, title: "Visible in screen capture", subtitle: "Include clipboard windows in screen sharing", keyPath: \.showInScreenCapture))),
            item("clipboardPreviews", .clipboard, "Link previews", "Private web previews on link cards", ["링크", "미리보기"], made(ClipboardPreferenceRow(icon: "link", tint: .teal, title: "Link previews", subtitle: "Private link previews, off by default", keyPath: \.networkPreviews))),
            item("clipboardLinkCards", .clipboard, "Link cards", "Show page titles and images on link cards; needs Link previews", ["link", "링크", "card", "카드", "title", "제목", "image", "이미지", "preview", "미리보기", "web", "웹"], made(ClipboardLinkCardsRow())),
            item("clipboardQuickModifier", .clipboard, "Quick paste modifier", "Modifier for quick paste with keys 1–9", ["붙여넣기", "단축키"], made(ClipboardModifierRow(role: .quick, title: "Quick paste modifier", subtitle: "Modifier for quick paste with keys 1–9"))),
            item("clipboardPlainModifier", .clipboard, "Plain text modifier", "Modifier for pasting without formatting", ["텍스트", "서식"], made(ClipboardModifierRow(role: .plain, title: "Plain text modifier", subtitle: "Modifier for pasting without formatting"))),
            item("clipboardStorage", .clipboard, "Storage & retention", "Retention, storage limits and excluded apps", ["저장", "용량", "보관", "히스토리", "shortcut", "hotkey", "단축키"], made(HubActionRow(icon: "externaldrive", tint: .brown, title: "Storage & retention", subtitle: "Retention, storage limits and excluded apps") {
                Button("Edit Storage…") { sheet.wrappedValue = .clipboardDetail }
            })),
        ]
    }

    private static func automationItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("gestures", .automation, "Gestures & triggers", "Edit gestures, actions and profiles", ["제스처", "트리거", "동작"], made(HubActionRow(icon: "hand.draw", tint: .orange, title: "Gestures & triggers", subtitle: "Edit gestures, actions and profiles") {
                Button("Edit Gestures…") { sheet.wrappedValue = .gestures }
            })),
            destination("launcherShortcut", .shortcuts, "Launcher shortcut", "Search apps, files and commands from any app",
                        ["⌘Space", "⌥Space", "command space", "cmd", "spacebar", "hotkey", "keyboard", "launchbar", "spotlight", "raycast",
                         "런치바", "런처", "실행기", "단축키", "커맨드스페이스바", "스포트라이트"], "magnifyingglass"),
            destination("quickEntryShortcut", .shortcuts, "Quick Entry shortcut", "Save a clipboard note, reminder or event",
                        ["quickentry", "⌃⌥N", "⌃⌥J", "⌥⇧Space", "hotkey", "keyboard", "빠른 입력", "빠른 메모", "빠른입력",
                         "퀵엔트리", "즉시 입력", "미리 알림", "일정", "클립보드 메모", "단축키"], "square.and.pencil"),
            destination("shortcutRecorder", .shortcuts, "Capture shortcuts", "Record and change capture and tool shortcuts",
                        ["캡처", "캡쳐", "스크린샷", "단축키", "키보드", "hotkey", "shortcut"], "command"),
            destination("launcherRows", .shortcuts, "Launcher row size", "Fit more results or use more space",
                        ["compact", "spacious", "density", "런치바", "런처", "행 크기", "간격", "밀도"], "list.bullet"),
            destination("launcherHotkeys", .shortcuts, "Launcher command keys", "Review or remove shortcuts for individual commands",
                        ["hotkeys", "command shortcuts", "런치바", "런처", "명령 키", "개별 명령", "바로가기"], "keyboard"),
            // 7.25: Keyboard Maestro's conflict palette.
            item("conflictPalette", .automation, "Ask when a shortcut runs several automations", "Pick one with 1–9, or A for all; off runs them all", ["conflict", "충돌", "palette", "팔레트", "shortcut", "단축키", "duplicate", "중복", "keyboard maestro"], made(HubToggleRow(icon: "list.number", tint: .orange, title: "Ask when a shortcut runs several automations", subtitle: "Pick one with 1–9, or A for all; off runs them all", key: ConflictPaletteSettings.key, fallback: true))),
            item("forceTouchStageHysteresis", .automation, "Force Touch stage hysteresis", "How far the pressure must ease off before a Force Touch stage can fire again", ["force touch", "포스 터치", "pressure", "압력", "stage", "단계", "hysteresis", "히스테리시스", "deep press", "강한 클릭"], made(HubSliderRow(icon: "hand.tap", tint: .orange, title: "Force Touch stage hysteresis", subtitle: "How far pressure eases off before a stage fires again", key: PressureStageTracker.hysteresisKey, fallback: PressureStageTracker.defaultHysteresis, range: PressureStageTracker.hysteresisRange, step: 0.01, percent: false, decimals: 2))),
            item("hyperKey", .automation, "Hyper key", "Hold Caps Lock or another key for ⌃⌥⇧⌘", ["hyper", "caps lock", "캡스락", "하이퍼", "modifier"], made(HyperKeyRow())),
            item("keyRemaps", .automation, "Remap keys", "Turn one key into another", ["remap", "리맵", "키 변경", "karabiner", "키보드"], made(KeyRemapRow())),
            item("reverseWheel", .automation, "Scroll direction", "Set mouse and trackpad direction with app exceptions", ["scroll", "wheel controls", "horizontal wheel", "스크롤", "휠", "마우스", "reverse", "natural"], made(ReverseWheelRow())),
            item("mouseNavigationAssist", .automation, "Mouse Back and Forward",
                 "Choose browser clicks or keyboard shortcuts for side buttons in Chrome and Safari",
                 ["mouse", "마우스", "뒤로가기", "앞으로가기", "사이드 버튼", "측면 버튼", "button 4", "button 5",
                  "navigation", "browser", "브라우저", "크롬", "사파리", "UGREEN", "유그린", "⌃←", "⌃→", "⌘[", "⌘]",
                  "Finder", "VS Code", "Xcode", "Slack", "everywhere"], made(MouseNavigationSettingsRow())),
            item("buttonDrag", .automation, "Drag with a mouse button", "Hold the middle or a side button and move to scroll or switch desktops",
                 ["mouse", "middle button", "side button", "drag", "scroll", "grab", "hand", "desktop", "space", "mission control", "마우스", "휠 버튼", "가운데 버튼", "끌어서 스크롤", "드래그", "데스크탑", "데스크톱 전환"],
                 made(ButtonDragRow())),
            item("pointerEngine", .automation, "Mouse movement", "Speed of each mouse and trackpad, linear movement and smooth wheel scrolling", ["mouse", "pointer", "speed", "tracking speed", "trackpad", "속도", "포인터 속도", "트랙패드", "linear", "smooth", "wheel controls", "smoothing exceptions", "가속도", "마우스"], made(PointerOptionsRow())),
        ]
    }

    private static func permissionItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            destination("permissions", .permissions, "Permission dashboard", "Accessibility, Screen Recording and Input Monitoring",
                        // 9.0-g: the page is Privacy now; "permissions" still finds it.
                        ["permissions", "privacy", "권한", "개인정보", "접근성", "손쉬운 사용", "입력 모니터링", "화면 기록"], "checkmark.shield"),
            item("privacySettings", .permissions, "Open System Settings", "Open macOS privacy settings", ["시스템 설정", "개인정보"], made(HubActionRow(icon: "gearshape.2", tint: .gray, title: "Open System Settings", subtitle: "Privacy & Security") {
                Button("Open System Settings") { AOMSystemSettings.open(.privacy) }
            })),
        ]
    }

    private static func dataItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("backups", .data, "Backups", "Automatic backups, retention and restore", ["advanced", "data", "backup settings", "백업", "복원", "스냅샷"], made(HubActionRow(icon: "clock.arrow.circlepath", tint: .orange, title: "Backups", subtitle: "Automatic backups, retention and restore") {
                Button("Manage Backups…") { sheet.wrappedValue = .backups }
            })),
            item("tutorial", .data, "Show Welcome Again", "The first-run welcome, its access and its shortcuts", ["welcome", "환영", "튜토리얼", "안내", "온보딩", "onboarding", "tour", "단축키"], made(HubActionRow(icon: "hand.wave", tint: .pink, title: "Show Welcome Again", subtitle: "The first-run welcome, its access and its shortcuts") {
                Button("Show") { NotificationCenter.default.post(name: .aomRestartTutorial, object: nil) }
            })),
            item("reset", .data, "Reset Preferences", "Restore defaults; keep automations and data", ["Reset", "factory settings", "restore defaults", "리셋", "초기화"], made(HubActionRow(icon: "arrow.counterclockwise", tint: .red, title: "Reset Preferences", subtitle: "Restore default preferences; keep automations and data") {
                Button("Restore Defaults…", role: .destructive) { NotificationCenter.default.post(name: .aomResetPreferences, object: nil) }
            })),
        ]
    }

    private static func aboutItems() -> [SettingItem] {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
        return [
            item("version", .about, "Version", "\(version) (build \(build))", ["버전", "빌드"], made(HubActionRow(icon: "app.badge", tint: .blue, title: "Version", subtitle: "\(version) (build \(build))") {
                Button("Release Notes") { NotificationCenter.default.post(name: .aomOpenReleaseNotes, object: nil) }
            })),
            // 8.9 (R-191): a permission macOS applies only to a new process.
            item("relaunch", .about, "Relaunch AOM", "Quit and reopen, for example after allowing a permission",
                 ["재시작", "다시 실행", "restart"], made(HubActionRow(icon: "arrow.triangle.2.circlepath", tint: .gray, title: "Relaunch AOM",
                                                                     subtitle: "Quit and reopen, for example after allowing a permission") {
                Button("Relaunch") { AOMRelaunch.relaunch() }
            })),
            // 9.4: Hancom's own words, which products made with its published format have to show.
            item("hangulNotice", .about, "Hangul documents", HangulDocument.notice, ["hwp", "hancom", "한글", "한컴", "고지"],
                 made(HubActionRow(icon: "doc.richtext", tint: .gray, title: "Hangul documents", subtitle: HangulDocument.notice) { EmptyView() })),
        ]
    }
}

extension Notification.Name {
    static let aomOpenCaptureOptions = Notification.Name("AOMSettingsOpenCaptureOptions")
    static let aomShowSettingsCategory = Notification.Name("AOMSettingsShowCategory")
    static let aomRestartTutorial = Notification.Name("AOMSettingsRestartTutorial")
    static let aomResetPreferences = Notification.Name("AOMSettingsResetPreferences")
    static let aomOpenReleaseNotes = Notification.Name("AOMSettingsOpenReleaseNotes")
}
