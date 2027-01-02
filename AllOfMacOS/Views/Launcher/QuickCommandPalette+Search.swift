import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Items

    func close() { isPresented = false }

    /// Rows that lead into AOM's own window: in the launcher, AOM comes forward.
    func showAOM() {
        if host == .launcher { AppDelegate.current?.showMainWindow() }
    }

    func openAOMSettings() {
        if host == .launcher { AppDelegate.current?.openSettingsWindow() } else { openSettings() }
    }

    private func captureKeys(_ action: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: action)?.displayString
    }

    private var keepAwakeTitle: String {
        KeepAwakeService.shared.isActive
            ? "Turn Off Keep Awake\(KeepAwakeService.shared.remainingDescription.map { " (\($0))" } ?? "")"
            : "Keep Awake"
    }

    /// A rule's session comes back at the next display or power change.
    private var keepAwakeSubtitle: String {
        let awake = KeepAwakeService.shared
        guard awake.isActive else { return "Keep the Mac awake while the display can sleep" }
        return awake.origin == .externalDisplay
            ? "Started by the external display rule; it turns on again at the next display or power change"
            : "Let the Mac sleep again"
    }

    struct WindowLayout {
        let id: String
        let title: String
        let subtitle: String
        let type: ActionType
        let keywords: String
    }

    /// 6.7: a root command that opens a launcher screen.
    struct ScreenCommand {
        let id: String
        let route: PaletteRoute
        let subtitle: String
        let aliases: [String]
        var keywords = ""
    }

    static let screenCommands: [ScreenCommand] = [
        .init(id: "automation.catalog", route: .automationCatalog, subtitle: "Choose an action to configure · 자동화 만들기",
              aliases: ["configure automation", "자동화 만들기"]),
        // 7.11 (spec §1): force quit any process with one Return.
        .init(id: "system.screen.killProcess", route: .killProcess,
              subtitle: "Force quit an app, helper or command-line process · 프로세스 강제 종료",
              aliases: ["kill process", "killprocess", "kill", "killapps", "kill apps", "force quit", "kill -9", "pkill",
                        "프로세스 강제 종료", "프로세스 종료", "강종", "강제 종료", "강제종료"],
              keywords: "process pid activity monitor helper cli terminal sigkill 프로세스 작업 관리자"),
        // 7.12 (Codex 30-app #3): free times from your calendars, as text.
        .init(id: "calendar.screen.freeTimes", route: .availability,
              subtitle: "Pick up to three free times and copy them — no titles or people · 가능 시간 복사",
              aliases: ["free times", "free time", "availability", "copy availability", "when am i free", "meeting times",
                        "가능 시간", "가능 시간 복사", "빈 시간", "회의 시간", "일정 제안"],
              keywords: "calendar fantastical proposal schedule slot meeting 캘린더 회의 약속 빈시간"),
        .init(id: "system.screen.killApps", route: .killApps,
              subtitle: "Quit an app the normal way, so it can save · 일반 종료",
              aliases: ["quit app", "quit apps", "앱 종료", "일반 종료", "종료", "앱 끄기"],
              keywords: "process activity monitor memory 메모리 작업 관리자"),
        .init(id: "system.screen.uninstall", route: .uninstallApps,
              subtitle: "Review an app and its leftovers, then move them to the Trash · 앱 삭제",
              aliases: ["uninstall", "uninstall app", "uninstall apps", "unistall", "unistall app", "uninstal",
                        "remove app", "delete app", "앱 삭제", "앱 제거", "삭제", "제거"],
              keywords: "appcleaner pearcleaner leftovers 잔여 파일 trash"),
        .init(id: "audio.screen.devices", route: .soundDevices,
              subtitle: "Output, input and volume · 사운드 출력·입력",
              aliases: ["sound", "output", "input", "audio output", "speaker", "출력", "입력", "스피커", "사운드"],
              keywords: "airpods homepod airplay microphone 마이크 볼륨 volume 홈팟 에어팟"),
        .init(id: "clipboard.screen.history", route: .clipboard,
              subtitle: "Search everything you copied and paste it · 클립보드 기록",
              aliases: ["clipboard", "clipboard history", "clip", "클립보드", "복사 기록"],
              keywords: "paste history copied 붙여넣기"),
        .init(id: "window.screen.layouts", route: .windowLayouts,
              subtitle: "Halves, quarters, thirds and pins for the front window · 창 배치",
              aliases: ["window", "windows", "tile", "layout", "창", "창 배치", "창 정렬"],
              keywords: "rectangle moom snap 분할 maximize"),
        .init(id: "system.screen.keepAwake", route: .keepAwake,
              subtitle: "Keep the Mac awake for a while · 잠자기 방지",
              aliases: ["keep awake", "caffeinate", "caffeine", "amphetamine", "잠자기 방지", "카페인"],
              keywords: "sleep timer awake 깨어 있기"),
        .init(id: "ai.screen.ask", route: .ai,
              subtitle: "Choose a model and write a question · AI 질문",
              aliases: ["ai", "ask", "ask ai", "claude", "claude code", "codex", "chatgpt", "gpt", "deepseek", "ollama",
                        "apple intelligence", "질문", "물어보기", "에이아이"],
              keywords: "llm assistant agent quick ai 클로드 코덱스"),
        .init(id: "battery.screen", route: .battery,
              subtitle: "Charge limit, hold, top up and discharge · 배터리 (AlDente)",
              aliases: ["battery", "배터리", "aldente", "charge limit", "충전 제한", "bypass", "바이패스"],
              keywords: "hold top up discharge sailing 방전 완충 충전"),
        .init(id: "browser.screen.tabs", route: .browserTabs,
              subtitle: "Safari, Chrome, Arc, Edge, Brave and Vivaldi · ↩ brings the tab forward · 브라우저 탭",
              aliases: ["tabs", "browser tabs", "search tabs", "탭", "탭 검색", "브라우저 탭"],
              keywords: "safari chrome arc edge brave vivaldi tab 사파리 크롬"),
        // 9.8.
        .init(id: "browser.screen.sameTabs", route: .sameTabs,
              subtitle: "Tabs open twice in Chrome, Arc, Edge, Brave and Vivaldi · 같은 주소의 탭",
              aliases: ["duplicate tabs", "same tabs", "tabs with the same address", "중복 탭", "같은 탭", "같은 주소"],
              keywords: "browser chrome arc edge brave vivaldi twice double 크롬 탭 정리"),
        .init(id: "files.screen.reminders", route: .fileReminders,
              subtitle: "Files to come back to, by time · 파일 다시 알림",
              aliases: ["file reminders", "remind me", "come back to", "파일 알림", "다시 알림", "파일 리마인더"],
              keywords: "reminder snooze later due shelf 알림 나중에 선반"),
        .init(id: "launcher.screen.themes", route: .themes,
              subtitle: "Theme, opacity and blur of this launcher · 런처 테마",
              aliases: ["theme", "themes", "change theme", "launcher theme", "launcher opacity", "launcher transparency",
                        "테마", "런처 테마", "런처 투명도", "투명도"],
              keywords: "dark light midnight ocean forest plum rose mint glass blur opacity 유리 블러 불투명도 다크 라이트"),
        .init(id: "system.screen.menubar", route: .menuBarItems,
              subtitle: "Find any app's menu bar icon, even behind the notch, and open it · 메뉴바 아이콘",
              aliases: ["menu bar", "menubar", "menu bar items", "status items", "메뉴바", "메뉴 막대", "ice", "bartender"],
              keywords: "notch hidden icons extras tray 노치 숨은 아이콘"),
        // 7.2 (Oracle report 05 §3-A, B, F, H).
        .init(id: "emoji.screen", route: .emoji, subtitle: "Find an emoji or symbol by name and type it · 이모지 (:fire)",
              aliases: ["emoji", "emojis", "symbols", "emoji picker", "이모지", "이모티콘", "기호", "특수문자"],
              keywords: "smiley face heart 웃음 하트 표정"),
        // 7.23 (Monodraw's character picker).
        .init(id: "symbols.screen", route: .symbols, subtitle: "Box drawing, arrows, maths, shapes, currency · 기호 (→ ≠ ─ ₩)",
              aliases: ["symbols", "symbol picker", "box drawing", "arrows", "special characters", "기호", "특수기호", "화살표"],
              keywords: "unicode character math currency box line 수학 통화 선"),
        .init(id: "snippets.screen", route: .snippets, subtitle: "Paste saved text by its keyword; it also expands as you type · 스니펫",
              aliases: ["snippet", "snippets", "text expansion", "스니펫", "상용구", "자주 쓰는 문구"],
              keywords: "typed string abbreviation espanso textexpander 텍스트 확장"),
        .init(id: "scripts.screen", route: .scripts, subtitle: "Your scripts as commands — Raycast script commands work too · 스크립트",
              aliases: ["script", "scripts", "script commands", "스크립트"], keywords: "shell bash python zsh raycast"),
        .init(id: "schedule.screen", route: .schedule, subtitle: "Today and the next seven days; join a meeting link · 일정",
              aliases: ["calendar", "schedule", "my schedule", "agenda", "일정", "캘린더", "오늘 일정"],
              keywords: "events meeting zoom meet teams 회의 약속"),
        .init(id: "contacts.screen", route: .contacts, subtitle: "Copy an address, call or message someone · 연락처",
              aliases: ["contacts", "contact", "people", "연락처", "주소록"], keywords: "phone email call message 전화 이메일 문자"),
        .init(id: "system.screen.commands", route: .system,
              subtitle: "Lock, sleep, restart, empty Trash, dark mode … · 시스템 명령",
              aliases: ["system", "system commands", "시스템", "시스템 명령"],
              keywords: "lock sleep restart shut down log out trash eject dark mode 잠금 재시동"),
    ]

    /// Layouts WindowManager already performs (halves, quarters, thirds).
    static let windowLayouts: [WindowLayout] = [
        .init(id: "topHalf", title: "Tile Window Top Half", subtitle: "Move the front window to the top half",
              type: .snapWindowTopHalf, keywords: "위 절반 top half"),
        .init(id: "bottomHalf", title: "Tile Window Bottom Half", subtitle: "Move the front window to the bottom half",
              type: .snapWindowBottomHalf, keywords: "아래 절반 bottom half"),
        .init(id: "topLeft", title: "Tile Window Top Left Quarter", subtitle: "Move the front window to the top left quarter",
              type: .snapWindowTopLeft, keywords: "4분할 왼쪽 위 quarter corner"),
        .init(id: "topRight", title: "Tile Window Top Right Quarter", subtitle: "Move the front window to the top right quarter",
              type: .snapWindowTopRight, keywords: "4분할 오른쪽 위 quarter corner"),
        .init(id: "bottomLeft", title: "Tile Window Bottom Left Quarter", subtitle: "Move the front window to the bottom left quarter",
              type: .snapWindowBottomLeft, keywords: "4분할 왼쪽 아래 quarter corner"),
        .init(id: "bottomRight", title: "Tile Window Bottom Right Quarter", subtitle: "Move the front window to the bottom right quarter",
              type: .snapWindowBottomRight, keywords: "4분할 오른쪽 아래 quarter corner"),
        .init(id: "leftThird", title: "Tile Window Left Third", subtitle: "Move the front window to the left third",
              type: .snapWindowLeftThird, keywords: "3분할 왼쪽 1/3 third"),
        .init(id: "centerThird", title: "Tile Window Center Third", subtitle: "Move the front window to the center third",
              type: .snapWindowCenterThird, keywords: "3분할 가운데 1/3 third"),
        .init(id: "rightThird", title: "Tile Window Right Third", subtitle: "Move the front window to the right third",
              type: .snapWindowRightThird, keywords: "3분할 오른쪽 1/3 third"),
        .init(id: "leftTwoThirds", title: "Tile Window Left Two Thirds", subtitle: "Move the front window to the left two thirds",
              type: .snapWindowLeftTwoThirds, keywords: "3분할 왼쪽 2/3 two thirds"),
        .init(id: "rightTwoThirds", title: "Tile Window Right Two Thirds", subtitle: "Move the front window to the right two thirds",
              type: .snapWindowRightTwoThirds, keywords: "3분할 오른쪽 2/3 two thirds"),
        .init(id: "center", title: "Center Window", subtitle: "Center the front window on its screen",
              type: .centerWindow, keywords: "가운데 center"),
    ]

    /// 9.6: the window beside the one in front. They lay nothing out, so they
    /// have no picture of an area.
    static let windowNeighbors: [WindowLayout] = [
        .init(id: "focusLeft", title: "Focus Window Left", subtitle: "Move the keyboard to the window on the left · 왼쪽 창으로",
              type: .focusWindowLeft, keywords: "switch neighbor beside 왼쪽 창 포커스 이동 옆 창"),
        .init(id: "focusRight", title: "Focus Window Right", subtitle: "Move the keyboard to the window on the right · 오른쪽 창으로",
              type: .focusWindowRight, keywords: "switch neighbor beside 오른쪽 창 포커스 이동 옆 창"),
        .init(id: "focusUp", title: "Focus Window Above", subtitle: "Move the keyboard to the window above · 위쪽 창으로",
              type: .focusWindowUp, keywords: "switch neighbor up top 위 위쪽 창 포커스 이동"),
        .init(id: "focusDown", title: "Focus Window Below", subtitle: "Move the keyboard to the window below · 아래쪽 창으로",
              type: .focusWindowDown, keywords: "switch neighbor down bottom 아래 아래쪽 창 포커스 이동"),
    ]

    var trimmed: String { PaletteSearch.trimmedQuery(query) }
    var isSearching: Bool { !trimmed.isEmpty }

    /// Rows that stay as they are from letter to letter; `part` names them.
    /// The rows of a screen show no hotkey or alias of their own.
    func fixedRows(_ part: String, hotkeys: Bool = true, _ build: () -> [PaletteItem]) -> [PaletteItem] {
        resultsCache.fixed(part, for: .init(refresh: refreshToken, generation: fixedGeneration, isSearching: isSearching,
                                            minute: Int(Date().timeIntervalSinceReferenceDate / 60))) {
            hotkeys ? build().map(withHotkey) : build()
        }
    }

    /// A running timer's row counts by the second, so it is made each time.
    private func commandRows() -> [PaletteItem] {
        var rows = fixedRows("commands", commandItems)
        let timers = AOMTimers.shared.timers
        guard !timers.isEmpty, let place = rows.firstIndex(where: { $0.id == "tool.mirror" }) else { return rows }
        rows.insert(contentsOf: timers.map { timer in
            var item = PaletteItem(id: "timer.cancel." + timer.id.uuidString, title: "Cancel \(timer.title)",
                                   subtitle: "\(AOMIslandModel.clock(Int(timer.remaining(at: Date())))) left · 타이머 취소", icon: "timer",
                                   section: .commands, primary: PaletteAction(title: "Run") { close(); AOMTimers.shared.cancel(timer.id) })
            item.usesCatalogCaption = true
            item.keywords = "timer cancel stop \(timer.label) 타이머 취소 끄기"
            return withHotkey(item)
        }, at: place)
        return rows
    }

    private var allItems: [PaletteItem] {
        var items: [PaletteItem] = []
        // Build only the requested providers, before allocating action
        // closures, loading icons or scoring the launcher catalog.
        switch searchScope {
        case .apps:
            return applicationItems().map(withHotkey)
        case .tools:
            let related = isSearching ? menuItems() : []
            let typed = timerItems() + makerItems() + keepAwakeDurationItems() + focusDurationItems()
            return typed.map(withHotkey) + commandRows()
                + fixedRows("places") { navigationItems() + coachItems() } + related.map(withHotkey) + systemSettingsRows()
        // 9.0-f: Clips and Captures list deeper than the All scope does.
        case .clips:
            return fixedRows("clips.60") { clipboardItems(limit: 60) }
        case .captures:
            return fixedRows("captures.30") { captureItems(limit: 30) }
        case .actions:
            return fixedRows("actions") { automationItems() + sceneRootItems() + scriptRootItems() + snippetRootItems() }
        case .files:
            let search = isSearching ? [fileSearchItem()] : []
            return (recentFileItems() + folderFavoriteRows() + search).map(withHotkey)
        case .all:
            break
        }
        items += recentQueryItems()
        items += upNextItems()
        items += emojiRootItems()
        // 9.2 (re-review 07-15): the sum and the quicklink are looked for once.
        let sum = isSearching ? AOMCalculator.evaluate(trimmed) : nil
        items += sum.map(calculatorItems) ?? []
        let world = sum == nil ? worldItems() : []
        items += world
        let duration = timerItems() + makerItems() + keepAwakeDurationItems() + focusDurationItems()
        items += duration.isEmpty && world.isEmpty && sum == nil ? sentenceItems() : duration
        let quicklink = typedQuicklink
        items += quicklinkItems(quicklink)
        items += scriptInlineArgumentItems()
        items = items.map(withHotkey)
        items += commandRows()
        items += fixedRows("library") { automationItems() + clipboardItems() + captureItems() }
        items += recentFileItems().map(withHotkey)
        items += fixedRows("places") { navigationItems() + coachItems() }
        guard isSearching else { return items + suggestedApplicationItems().map(withHotkey) }
        items += applicationItems().map(withHotkey)
        items += systemSettingsRows()
        items += fixedRows("saved") { snippetRootItems() + sceneRootItems() + finderRootItems() + folderFavoriteRows() + scriptRootItems() }
        let found = contactRootItems() + eventSearchItems() + menuItems() + bookmarkItems() + fallbackItems(searchesWeb: quicklink == nil)
        return items + found.map(withHotkey)
    }

    /// macOS's own settings pages, after AOM's commands and the apps.
    private func systemSettingsRows() -> [PaletteItem] {
        guard isSearching else { return [] }
        let words = trimmed.contains(" "), pages = PaletteSystemSettings.pages(for: trimmed)
        return fixedRows(words ? "macos.words" : "macos.\(pages.count)") {
            pages.map { page in
                var item = PaletteItem(id: page.id, title: page.title, subtitle: "macOS · \(page.korean)", icon: page.symbol, section: .navigation,
                                       primary: PaletteAction(title: "Open", opensOnHangulCommit: true) {
                                           close()
                                           if let url = page.url { NSWorkspace.shared.open(url) }
                                       },
                                       accessory: "System Settings")
                item.usesCatalogCaption = true
                item.keywords = page.keywords(besideAnother: words)
                return item
            }
        }
    }

    func copyToClipboard(_ text: String, announce: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        GestureHUD.shared.show(title: "Copied", detail: announce)
    }

    /// 8.7 (from 8.5, Raycast's calculator): the time somewhere ("time in tokyo",
    /// "3pm pst in seoul"), days to a date ("크리스마스까지", "100일 후") and
    /// money ("100 usd in krw", "10만원"), pinned and copied like a sum.
    private func worldItems() -> [PaletteItem] {
        guard isSearching else { return [] }
        var answer = AOMWorldClock.answer(trimmed) ?? AOMWeekdayAnswer.answer(trimmed) ?? AOMDateMath.answer(trimmed)
        if answer == nil {
            let money = PaletteCurrencyRates.shared
            guard let request = AOMCurrency.parse(trimmed, known: money.known) else { return [] }
            money.refreshIfStale()
            answer = AOMCurrency.answer(request, home: money.home, rates: money.rates, date: money.day)
            if answer == nil {
                // 9.3.1: without the internet it went on "getting" them for good.
                return [PaletteItem(id: "calculator.world", title: money.failed ? "No Exchange Rates" : "Getting Exchange Rates…",
                                    subtitle: money.failed ? "The ECB couldn't be reached · tries again in ten minutes"
                                        : "The ECB's daily rates · needs the internet once", icon: "dollarsign.circle",
                                    section: .calculator, primary: PaletteAction(title: money.failed ? "Unavailable" : "Wait", effect: .stay) {},
                                    placement: .pinned, accessory: "Currency", isDimmed: true)]
            }
        }
        guard let answer else { return [] }
        var secondaries = [PaletteAction(title: "Copy Full Answer", symbol: "text.quote", quickRole: .copy) {
            close(); copyToClipboard("\(answer.title) (\(answer.subtitle))", announce: answer.title)
        }]
        // 8.18 (spec U04; Dot, One Thing): a day to count to can stay beside
        // AOM's icon ("Christmas D-4") until the day after it.
        if let pin = AOMDateMath.pinnableDay(trimmed) {
            secondaries.append(PaletteAction(title: "Pin to Menu Bar", symbol: "pin") {
                close(); MenuBarDDays.pin(name: pin.name, day: pin.day)
            })
        }
        var row = PaletteItem(
            id: "calculator.world", title: answer.title, subtitle: answer.subtitle, icon: "equal.square", section: .calculator,
            primary: PaletteAction(title: "Copy Answer", symbol: "doc.on.doc") {
                close(); copyToClipboard(answer.copy, announce: answer.title)
            },
            secondaries: secondaries,
            placement: .pinned, accessory: answer.kind.rawValue)
        row.sendText = answer.copy
        return [row]
    }

    private func calculatorItems(_ result: AOMCalculator.Result) -> [PaletteItem] {
        let question = result.expression ?? trimmed
        let kind: String
        switch result.kind {
        case .number: kind = "Calculation"
        case .conversion: kind = "Conversion"
        case .base: kind = "Number base"
        }
        return [PaletteItem(
            id: "calculator", title: AOMCalculator.grouped(result.display), subtitle: question, icon: "equal.square", section: .calculator,
            primary: PaletteAction(title: "Copy Answer", symbol: "doc.on.doc") {
                close(); copyToClipboard(result.display, announce: result.display)
            },
            secondaries: [PaletteAction(title: "Copy Equation", symbol: "equal", quickRole: .copy) {
                close(); copyToClipboard("\(question) = \(result.display)", announce: "\(question) = \(result.display)")
            }],
            placement: .pinned, accessory: kind)].map { item in
                var item = item
                item.sendText = result.display
                return item
            }
    }

    /// 7.69 (UI/UX spec from the Ghidra pass, item 3; KeepingYouAwake's
    /// duration menu): "깨우기 45분", "awake 2h" or "잠자기 방지 1시간 반"
    /// is that session, pinned above the results like the calculator.
    /// Return starts it; it replaces a running session the way the 30-minute
    /// row does. The end time is read when the row is built.
    private func keepAwakeDurationItems() -> [PaletteItem] {
        guard isSearching, let request = KeepAwakeDurationQuery.parse(trimmed) else { return [] }
        let span = KeepAwakeDurationQuery.title(minutes: request.minutes)
        let title = request.keepDisplay ? "Keep Display On for \(span)" : "Keep Awake for \(span)"
        if KeepAwakeService.shared.blockedByLowPower() {
            return [PaletteItem(
                id: "system.keepAwake.custom", title: title,
                subtitle: "Blocked by the Low Power Mode rule", icon: "battery.25percent", section: .commands,
                primary: PaletteAction(title: "Review Rules", effect: .push(.keepAwake)) {},
                placement: .pinned, accessory: "Off")]
        }
        let ends = Date().addingTimeInterval(TimeInterval(request.minutes * 60))
            .aomTime
        let subtitle = request.keepDisplay ? "The display stays on until \(ends) · 화면 계속 켜기"
                                           : "Until \(ends) · Display may sleep · 잠자기 방지"
        var row = PaletteItem(
            id: "system.keepAwake.custom", title: title, subtitle: subtitle, icon: "timer", section: .commands,
            primary: PaletteAction(title: "Start") {
                close()
                KeepAwakeService.shared.start(minutes: request.minutes, keepDisplay: request.keepDisplay)
            },
            placement: .pinned, accessory: KeepAwakeService.shared.isActive ? "Replaces session" : nil)
        row.usesCatalogCaption = true
        return [row]
    }

    /// 8.7 (from 8.5, Raycast Focus): "focus 50m", "집중 1시간" is that session,
    /// pinned above the results like a Keep Awake length; Return starts it.
    private func focusDurationItems() -> [PaletteItem] {
        guard isSearching, let minutes = KeepAwakeDurationQuery.focusMinutes(trimmed) else { return [] }
        // 8.18: a session started "Until it ends" isn't replaced from here.
        guard FocusSession.shared.run == nil || FocusSession.shared.canInterrupt else { return [] }
        let ends = Date().addingTimeInterval(TimeInterval(minutes * 60)).aomTime
        var row = PaletteItem(
            id: "focus.custom", title: "Focus for \(KeepAwakeDurationQuery.title(minutes: minutes))",
            subtitle: "Until \(ends) · messaging, social and video apps stay hidden · 집중 모드", icon: "moon.fill",
            section: .commands,
            primary: PaletteAction(title: "Start") { close(); FocusSession.shared.start(minutes: minutes) },
            placement: .pinned, accessory: FocusSession.shared.run != nil ? "Replaces session" : nil)
        row.usesCatalogCaption = true
        return [row]
    }

    /// 9.0 (Horo, Raycast Timer): "timer 10 tea" or "타이머 3분 라면" is that
    /// timer; the word alone offers eight lengths.
    private func timerItems() -> [PaletteItem] {
        guard isSearching else { return [] }
        func row(_ seconds: Int, label: String, id: String) -> PaletteItem {
            let ends = Date().addingTimeInterval(TimeInterval(seconds)).aomTime
            var row = PaletteItem(
                id: id, title: "Timer for \(AOMTimerQuery.words(seconds))" + (label.isEmpty ? "" : ": \(label)"),
                subtitle: "Rings at \(ends) · 타이머", icon: "timer", section: .commands,
                primary: PaletteAction(title: "Start") {
                    close()
                    if AOMTimers.shared.start(seconds: seconds, label: label) == nil {
                        GestureHUD.shared.show(title: "Timer", detail: "\(AOMTimers.limit) timers are running already", icon: "timer", kind: .busy)
                    }
                },
                placement: .pinned)
            row.usesCatalogCaption = true
            return row
        }
        if AOMTimerQuery.isBare(trimmed) {
            return AOMTimerQuery.presets.map { row($0 * 60, label: "", id: "timer.\($0)") }
        }
        return AOMTimerQuery.parse(trimmed).map { [row($0.seconds, label: $0.label, id: "timer.custom")] } ?? []
    }

    /// 9.0 (DevUtils): "qr https://…" is that code, "password 20" a new
    /// password that no clipboard history keeps.
    private func makerItems() -> [PaletteItem] {
        guard isSearching, let request = AOMMakerQuery.parse(trimmed) else { return [] }
        switch request {
        case .qr(let text):
            return [PaletteItem(id: "make.qr", title: "QR Code", subtitle: text, icon: "qrcode", section: .commands,
                                primary: PaletteAction(title: "Show") { close(); AOMMakers.openQR(text) },
                                secondaries: [PaletteAction(title: "Copy Image", symbol: "doc.on.doc", quickRole: .copy) { close(); AOMMakers.copyQR(text) }],
                                placement: .pinned)]
        case .password(let length, let symbols):
            var row = PaletteItem(id: "make.password", title: "Password, \(length) Characters",
                                  subtitle: "\(AOMPasswordMaker.bits(length: length, symbols: symbols)) bits, not kept in clipboard history · 비밀번호 만들기",
                                  icon: "key.fill", section: .commands,
                                  primary: PaletteAction(title: "Copy") { close(); AOMMakers.copyPassword(length: length, symbols: symbols) },
                                  placement: .pinned)
            row.usesCatalogCaption = true
            return [row]
        }
    }

    /// 7.23 (DeepSeek design reference §2.2, Fantastical): a sentence with a
    /// day or time ("내일 3시 회의") offers itself as an event (↩) or a
    /// reminder (⌘↩) above the results. Anything that doesn't parse, names
    /// no time ("오늘 할일" is a search), or is a calculation (not asked here)
    /// searches as before, with no error.
    private func sentenceItems() -> [PaletteItem] {
        guard isSearching, trimmed.contains(" "),
              let sentence = QuickEntryParser.parse(trimmed), sentence.hasTime else { return [] }
        let text = trimmed
        func add(_ destination: QuickEntryStore.Destination) {
            close()
            Task { @MainActor in
                let outcome = await QuickEntryStore.shared.save(text, to: destination)
                switch outcome {
                case .saved(let detail): GestureHUD.shared.show(title: destination == .event ? "Event Added" : "Reminder Added", detail: detail)
                case .failed(let title, let why, _): GestureHUD.shared.show(title: title, detail: why)
                }
            }
        }
        return [PaletteItem(
            id: "sentence", title: "Add “\(sentence.title)”", subtitle: QuickEntryParser.describe(sentence) + " · Calendar",
            icon: "calendar.badge.plus", section: .commands,
            primary: PaletteAction(title: "Add to Calendar", symbol: "calendar") { add(.event) },
            secondaries: [PaletteAction(title: "Add as Reminder", symbol: "checklist") { add(.reminder) }],
            placement: .pinned, accessory: "Event")]
    }

    /// "g cats", or "구글 고양이" when no app is called that ("구글 크롬").
    var typedQuicklink: PaletteQuicklinks.Match? {
        let links = quicklinks.links
        if let match = PaletteQuicklinks.match(query, in: links) { return match }
        guard trimmed.contains(" ") else { return nil }
        return Self.spokenQuicklink(trimmed, in: links) { text in
            PaletteApplications.all().contains { app in ([app.name] + app.others).contains { $0.range(of: text, options: [.caseInsensitive, .anchored]) != nil } }
        }
    }

    static func spokenQuicklink(_ text: String, in links: [PaletteQuicklink], isApp: (String) -> Bool) -> PaletteQuicklinks.Match? {
        for text in [text, HangulLayoutConverter.mistypedWords(text)].compactMap({ $0 }) {
            if let match = PaletteQuicklinks.spokenMatch(text, in: links) { return isApp(text) ? nil : match }
        }
        return nil
    }

    private func quicklinkItems(_ match: PaletteQuicklinks.Match?) -> [PaletteItem] {
        guard isSearching else { return [] }
        let links = quicklinks.links
        if let match {
            let link = match.link
            if link.keyword.lowercased() == "brew", link.template == "https://formulae.brew.sh/formula/{query}" {
                if LauncherTool.entries.contains(where: { $0.aliases.contains(trimmed.lowercased()) }) { return [] }
                let term = LauncherTool.packageQuery(match.query)
                if Homebrew.isValidSearchText(term) {
                    let tool = LauncherTool.brew(.search, term)
                    return [PaletteItem(id: "brew.lookup", title: "Search Homebrew for “\(term)”",
                                        subtitle: "Formulae and casks · in this launcher", icon: tool.symbol, section: .commands,
                                        primary: PaletteAction(title: "Search", effect: .push(.tool(tool))) {}, placement: .pinned)]
                }
            }
            guard !match.query.isEmpty, let url = PaletteQuicklinks.url(for: link, query: match.query) else {
                return [PaletteItem(id: "quicklink.\(link.id)", title: "Search \(link.name)…",
                                    subtitle: "Type what to search for after “\(link.keyword) ”", icon: "link",
                                    section: .quicklinks,
                                    primary: PaletteAction(title: "Type a Search", effect: .stay, saysDone: false) { isFieldFocused = true },
                                    placement: .pinned, accessory: link.keyword)]
            }
            return [PaletteItem(id: "quicklink.\(link.id)", title: "Search \(link.name) for “\(match.query)”",
                                subtitle: url.host ?? url.absoluteString, icon: "link", section: .quicklinks,
                                primary: PaletteAction(title: "Open", symbol: "arrow.up.forward.app") {
                                    close(); NSWorkspace.shared.open(url)
                                },
                                secondaries: [PaletteAction(title: "Copy URL", symbol: "doc.on.doc", quickRole: .copy) {
                                    close(); copyToClipboard(url.absoluteString, announce: url.absoluteString)
                                }],
                                placement: .pinned, accessory: link.keyword)]
        }
        return PaletteQuicklinks.suggestions(trimmed, in: links).map { link in
            var item = PaletteItem(id: "quicklink.\(link.id)", title: link.name,
                        subtitle: PaletteQuicklinks.hasPlaceholder(link) ? "Type “\(link.keyword) ” and a search" : "Quicklink",
                        icon: "link", section: .quicklinks,
                        // 6.7 (report L1): the panel stays while the keyword waits for its search.
                        primary: PaletteAction(title: PaletteQuicklinks.hasPlaceholder(link) ? "Use Quicklink" : "Open",
                                               effect: PaletteQuicklinks.hasPlaceholder(link) ? .stay : .close) {
                            if PaletteQuicklinks.hasPlaceholder(link) {
                                query = link.keyword + " "
                                isFieldFocused = true
                            } else if let url = PaletteQuicklinks.url(for: link, query: "") {
                                close(); NSWorkspace.shared.open(url)
                            }
                        },
                        accessory: link.keyword)
            item.keywords = PaletteQuicklinks.spoken(link).joined(separator: " ")
            return item
        }
    }

    private func commandItems() -> [PaletteItem] {
        var items: [PaletteItem] = []
        func command(_ id: String, _ title: String, _ subtitle: String, _ icon: String, keys: String? = nil,
                     keywords: String = "",
                     primaryTitle: String = "Run", secondaries: [PaletteAction] = [], _ run: @escaping () -> Void) {
            var item = PaletteItem(id: id, title: title, subtitle: subtitle, icon: icon, section: .commands, shortcut: keys,
                                   primary: PaletteAction(title: primaryTitle) { close(); run() }, secondaries: secondaries)
            // Search aliases (Korean names among them); `keys` is only the keycap.
            item.usesCatalogCaption = !id.hasPrefix("vault.2fa.")
            item.keywords = keywords
            items.append(item)
        }
        // 6.7: commands that open a screen of their own come first, with the
        // verbs people type for them (the Codex spec's aliases, typo included).
        for screen in Self.screenCommands {
            var item = PaletteItem(id: screen.id, title: screen.route.title, subtitle: screen.subtitle,
                                   icon: screen.route.symbol, section: .commands,
                                   primary: PaletteAction(title: "Open", symbol: "chevron.right", effect: .push(screen.route)) {})
            item.aliases = screen.aliases
            item.usesCatalogCaption = true
            item.keywords = screen.keywords
            items.append(item)
        }
        // Keycaps mirror the user's real bindings; unbound commands show none.
        // Capture Text resolves to the OCR binding, as in CaptureMenu.
        // 7.6 (Codex M08, M12).
        // 7.23: Quick Entry, the small field from any app (Things-style).
        command("quickentry", "Quick Entry", "A note, reminder or event from any app · 빠른 입력", "square.and.pencil",
                keys: GlobalHotKeyManager.shared.registeredQuickEntry?.displayString,
                keywords: "quick entry capture note jot remind todo things 빠른 입력 메모 할 일") { QuickEntryController.shared.show() }
        command("files.dualpane", "Two-Pane Browser", "Two folders side by side; drag to copy, ⌘ to move · 두 창 파일", "rectangle.split.2x1",
                keywords: "dual pane two pane commander transmit copy move files folders 파일 두 창 복사 이동") { AOMFileToolsLauncher.dualPane() }
        // 7.25 (DeepSeek 2026-11-28): remote files, backups, time, hotspot.
        command("files.remote", "Remote & Sync", "WebDAV, S3 and SFTP; preview and sync a folder · 원격 동기화", "externaldrive.connected.to.line.below",
                keywords: "remote sftp s3 webdav sync forklift transmit cloud server upload download 원격 서버 동기화 업로드") { AOMFileToolsLauncher.remoteFiles() }
        command("tools.backups", "Backups", "Copy a folder to a disk on a schedule, verified · 백업", "externaldrive.badge.timemachine",
                keywords: "backup mirror safetynet carbon copy cloner ccc rsync 백업 미러") { AOMFileToolsLauncher.backups() }
        // 9.3 (U1): what takes a while, in one list.
        command("tools.tasks", "Show Tasks", "Backups, transfers and conversions that run now · 작업 목록", "checklist",
                keywords: "tasks jobs progress running queue transfers stop retry failed 작업 목록 진행 중지 다시") { AOMJobList.open() }
        command("tools.hotspot", "Hotspot Saver", "Quit data-hungry apps on a hotspot · 핫스팟", "personalhotspot",
                keywords: "hotspot tethering data budget tripmode 핫스팟 테더링 데이터") { AOMFileToolsLauncher.hotspotSaver() }
        // 7.28 (DeepSeek roadmap-16 2026-11-29): dimming, presenting, notes, 2FA, links, batteries, connections.
        let dimOn = WindowDimmer.shared.isEnabled
        command("tools.dim", dimOn ? "Turn Off Window Dimming" : "Dim Behind Front Window", "Everything but the front window darker · 창 딤", "circle.lefthalf.filled",
                keywords: "hazeover dim focus fade background window darken 창 어둡게 딤 집중 배경") { WindowDimmer.shared.toggle() }
        command("present.draw", "Draw on Screen", "A pen over anything, in a screen share too; Esc ends · 화면 필기", "pencil.tip",
                keywords: "presentify annotate draw pen present whiteboard marker 발표 필기 그리기 판서") { PresenterOverlay.shared.toggleDrawing() }
        command("present.spotlight", "Spotlight Pointer", "Darken all but a circle around the pointer · 스포트라이트", "flashlight.on.fill",
                keywords: "presentify spotlight present focus pointer cursor 발표 스포트라이트 커서") { PresenterOverlay.shared.togglePointer(.spotlight) }
        command("present.highlight", "Highlight Pointer", "A yellow ring that follows the pointer · 커서 강조", "cursorarrow.rays",
                keywords: "presentify highlight pointer cursor ring present 커서 강조 발표") { PresenterOverlay.shared.togglePointer(.highlight) }
        command("present.magnifier", "Magnifier Lens", "The screen under the pointer, twice as large · 돋보기", "plus.magnifyingglass",
                keywords: "presentify magnifier magnify zoom lens loupe pointer present 돋보기 확대 렌즈 발표") { PresenterOverlay.shared.togglePointer(.magnifier) }
        command("present.keys", KeystrokeOverlay.shared.isActive ? "Hide Pressed Keys" : "Show Pressed Keys", "Large at the bottom of the screen, for whoever watches · 누른 키 표시", "keyboard",
                keywords: "keycastr keystrokes keys pressed shortcut present screen share 키 표시 누른 키 단축키 발표 화면 공유") { PresenterOverlay.shared.toggleKeys() }
        if AOMExtras.isOn(.workspaces) {
            let spaces = Workspaces.shared
            for number in WorkspacePlan.listed(occupied: Set(spaces.away.keys), current: spaces.current) where number != spaces.current {
                let apps = spaces.apps(in: number)
                command("workspace.\(number)", "Workspace \(number)", apps.isEmpty ? "Empty · 작업 공간" : apps.joined(separator: ", "), "\(number).square",
                        keywords: "workspace virtual desktop windows group 작업 공간 창 묶음") { spaces.go(to: number) }
                command("workspace.send.\(number)", "Send Window to Workspace \(number)", "The window in front goes, you stay · 창 보내기", "\(number).square.fill",
                        keywords: "workspace move send window group 작업 공간 창 보내기") { spaces.sendFront(to: number) }
            }
        }
        command("scratchpad", "Scratchpad", "Notes at the screen edge; a line ending in = adds up · 스크래치패드", "note.text",
                keywords: "sidenotes scratch scratchpad notes jot sticky memo calculator 메모 스크래치 노트 계산") { ScratchpadController.shared.toggle() }
        // 8.18 (spec UI 3, R02): the saved plan, a pause and the next round.
        let focus = FocusSession.shared
        if let run = focus.run {
            if focus.awaitsNextRound {
                command("focus.next", "Start Round \(run.round) of \(run.plan.rounds)", "The break is over · 다음 집중 라운드", "moon.fill",
                        keywords: "focus next round start continue pomodoro 집중 다음 라운드 시작") { focus.startNextRound() }
            }
            if focus.canInterrupt {
                if run.phase == .focus, !focus.awaitsNextRound, !run.isPaused(at: Date()) {
                    command("focus.pause", "Open Blocked Apps for \(FocusSession.pauseMinutes) Minutes", "Focus goes on counting · 집중 잠시 멈춤", "pause.circle",
                            keywords: "focus pause snooze break allow apps 집중 멈춤 잠깐 미루기") { focus.pause() }
                } else if run.isPaused(at: Date()) {
                    command("focus.resume", "Block Apps Again", "Ends the open minutes of this Focus round · 앱 다시 막기", "moon.fill",
                            keywords: "focus resume block apps 집중 다시 막기 재개") { focus.resumeBlocking() }
                }
                let left = focus.minutesLeft.map { "\(KeepAwakeDurationQuery.title(minutes: $0)) left" } ?? "Waiting for the next round"
                command("focus.end", "End Focus Session", "\(left) · 집중 끝내기", "moon.zzz",
                        keywords: "focus end stop session pomodoro 집중 종료 끝내기 포커스") { focus.stop(announce: true) }
            }
        } else {
            let plan = FocusSession.plan
            command("focus.plan", "Start Focus Plan", "\(plan.summary) · \(plan.protection.title.lowercased()) · 집중 계획 시작", "moon.fill",
                    keywords: "focus plan session pomodoro rounds 90 block distraction apps 집중 계획 세션 라운드 90분 뽀모도로 포커스") {
                focus.startPlan()
            }
            command("focus.start", "Start Focus Session", "25 minutes; type “focus 50m” for another length · 집중 모드", "moon.fill",
                    keywords: "focus session pomodoro block distraction apps 집중 모드 방해 차단 뽀모도로 포커스") {
                focus.start(minutes: 25)
            }
        }
        // 9.4: the everyday tools.
        for tool in EverydayCommand.allCases where tool.isOn {
            command(tool.itemID, tool.title, tool.detail, tool.symbol, keys: AOMKey.row(tool.itemID).keys, keywords: tool.keywords) { tool.run() }
        }
        // 9.0: the small utilities.
        command("tool.mirror", "Mirror", "Check the camera and microphone before a meeting · 거울 카메라 확인", "video.fill",
                keywords: "mirror camera webcam selfie microphone mic check preview meeting zoom 거울 카메라 웹캠 마이크 확인") { AOMMirror.shared.toggle() }
        command("tool.cleaning", "Cleaning Mode", "Locks the keys and blacks out the screen for a minute · 청소 모드", "lock.display",
                keywords: "clean cleaning keyboard lock wipe screen trackpad 청소 키보드 잠금 닦기 모드") { AOMCleaningMode.shared.start() }
        command("color.pick", "Pick Color", "A color on the screen, copied as \(AOMColorShelf.shared.format.title) · 색 추출", "eyedropper",
                keywords: "color colour picker eyedropper hex rgb 색 색상 추출 스포이드 컬러") { AOMColorShelf.shared.pick() }
        command("color.studio", "Color Studio", "Picked colors, formats and contrast · 컬러 스튜디오", "paintpalette.fill",
                keywords: "color colour palette contrast wcag formats oklch swiftui 색상 팔레트 대비") { AOMColorShelf.open() }
        command("vault.2fa", "2FA Codes", "Two-factor codes after Touch ID · 2단계 인증 코드", "lock.shield",
                keywords: "2fa totp otp authenticator step two two-factor verification code 인증 코드 2단계 otp") { AOMFileToolsLauncher.twoFactorCodes() }
        for account in TwoFactorVault.shared.accounts {
            command("vault.2fa." + account.id.uuidString, "2FA Code: \(account.title)", account.subtitle.isEmpty ? "Copy after Touch ID; cleared in 30 s" : "\(account.subtitle) · copy after Touch ID", "lock.shield",
                    keywords: "2fa totp otp code \(account.issuer) \(account.name) 인증 코드") {
                Task { @MainActor in
                    if await TwoFactorVault.shared.unlock() { TwoFactorVault.shared.copy(account) }
                }
            }
        }
        command("links.link", "Link Current Item", "Mark what's in front, then link it to a second item · 항목 연결", "link.badge.plus",
                keywords: "hookmark link connect related item file mail page 연결 링크 관련") { ItemLinks.shared.linkCurrentItem() }
        command("links.show", "Show Linked Items", "What the item in front is linked to · 연결된 항목", "link",
                keywords: "hookmark linked related items connections backlinks 연결된 관련 항목") { ItemLinks.shared.showRelatedToCurrentItem() }
        command("tools.btBatteries", "Bluetooth Batteries", "AirPods, keyboard and mouse levels; keep the microphone · 블루투스 배터리", "battery.75percent",
                keywords: "airbuddy bluetooth battery airpods headphones keyboard mouse microphone 블루투스 배터리 에어팟 마이크") { AOMFileToolsLauncher.bluetoothBatteries() }
        // 9.4: the ports of one's own projects, and what isn't committed or pushed.
        command("tools.localServers", "Local Servers", "Which project answers on which port, with Stop · 로컬 서버", "server.rack",
                keywords: "port localhost lsof listen dev server node vite kill 포트 서버 개발 로컬호스트 종료") { AOMFileToolsLauncher.localServers() }
        command("tools.repositories", "Repositories", "What isn’t committed or pushed yet · 저장소", "arrow.triangle.branch",
                keywords: "git repository commit push branch stash uncommitted 깃 저장소 커밋 푸시 브랜치") { AOMFileToolsLauncher.repositories() }
        command("tools.connections", "Network Connections", "Observed listeners, connections and app traffic · 포트와 네트워크 연결", "point.3.connected.trianglepath.dotted",
                keywords: "connections network port listen socket localhost traffic nettop firewall outbound little snitch lulu 방화벽 연결 네트워크 포트 트래픽") { AOMFileToolsLauncher.connections() }
        // 7.29 (DeepSeek R1, R3, R4)
        command("files.archives", "Archives", "Open 7z, RAR or protected ZIP; make ZIP, 7z, tar.xz · 압축 파일", "archivebox",
                keywords: "archive 7z 7zip rar zip tar xz password unzip extract compress betterzip keka 압축 풀기 비밀번호") { AOMFileToolsLauncher.archives() }
        command("files.convert", "Convert Media", "MP4, MOV, GIF, M4A, WAV, JPEG, HEIC, AVIF, WebP · 형식 변환", "arrow.triangle.2.circlepath.doc.on.clipboard",
                keywords: "convert permute format video audio image gif mp4 mov m4a wav heic avif webp 변환 동영상 이미지") { AOMFileToolsLauncher.convertMedia() }
        command("files.fitSize", "Fit to a Size", "A picture, PDF, film or sound no larger than 10 MB, or any size · 정한 용량에 맞춰 줄이기", "arrow.down.right.and.arrow.up.left",
                keywords: "fit size limit shrink compress smaller reduce mb kb upload attachment mail pdf photo video 용량 줄이기 압축 첨부 제출 메일 제한 메가") { AOMFileToolsLauncher.fitToSize() }
        command("files.hangul", "HWP to Text", "Copies a Hangul document as Markdown, tables included · 한글 문서를 글자로", "doc.richtext",
                keywords: "hwp hwpx hangul hancom markdown extract text 한글 문서 파일 한컴 아래아한글 텍스트 추출 변환 마크다운") { HangulText.pick() }
        command("files.excelCSV", "CSV for Excel", "A copy whose Korean isn’t broken in Excel; the original stays · 한글 깨지는 CSV 고치기", "tablecells",
                keywords: "csv excel korean encoding cp949 euc-kr utf-8 bom broken 엑셀 한글 깨짐 인코딩 변환 거래내역") { ExcelCSV.pick() }
        command("capture.steps", "Pictures as Steps", "Numbers several pictures under each other, in one to paste · 여러 장을 순서대로 한 장으로", "list.number",
                keywords: "steps guide how to tutorial numbered combine merge screenshots stitch 설명서 순서 번호 합치기 스크린샷 사용법") { PictureSteps.pick() }
        command("files.searchable", "Make a PDF Searchable", "Reads the words on a scan, on this Mac · 스캔한 PDF에서 글자 찾기", "text.magnifyingglass",
                keywords: "pdf ocr scan searchable text layer recognize 스캔 글자 인식 검색 되는 문서") { SearchablePDF.pick() }
        command("files.withoutLocation", "Copy Photos Without Location", "Copies to paste into a message; the photos stay as they are · 사진 위치 지우기", "location.slash",
                keywords: "photo picture location gps exif privacy send share metadata 사진 위치 정보 지우기 개인정보 보내기") { PhotoLocation.pick() }
        command("files.downloadSource", "Download Source", "See recorded source URLs, without checking websites · 다운로드 출처", "arrow.down.circle",
                keywords: "download source origin url metadata wherefroms 다운로드 출처 원본 주소") { DownloadSourceWindow.pick() }
        command("files.sharePreparation", "Prepare Sharing Copies", "Inspect images and make new PNG copies; known metadata checks · 공유용 사본 준비", "photo.badge.checkmark",
                keywords: "share submission images metadata privacy png photo copy gps 개인정보 사진 제출 공유 사본 메타데이터") { SharePreparationWindow.pick() }
        command("tools.ejectDiagnostics", "Eject Diagnostics", "Identify a volume and explain normal eject errors · 디스크 추출 실패 확인", "eject",
                keywords: "eject disk usb volume unmount error 외장 디스크 추출 실패") { AOMEjectDiagnosticsWindow.show() }
        command("tools.appUpdates", "App Updates", "Which apps have a newer version, App Store and Homebrew too · 앱 업데이트", "arrow.triangle.2.circlepath",
                keywords: "update upgrade version sparkle latest macupdater app store homebrew 업데이트 최신 버전 앱") { AOMFileToolsLauncher.appUpdates() }
        command("files.compare", "Compare Files", "Two texts line by line, or two images overlaid · 파일 비교", "rectangle.split.2x1",
                keywords: "compare diff kaleidoscope text image difference 비교 차이 diff") { AOMFileToolsLauncher.compareFiles() }
        command("menubar.strip", "Menu Bar Strip", "Every menu bar icon in one row, hidden ones first · 메뉴바 아이콘 띠", "menubar.rectangle",
                keywords: "menu bar icons notch hidden status items ice bar bartender 메뉴바 노치 숨은 아이콘") { MenuBarStripController.shared.show() }
        // 7.8 (Codex HB-03, ME-01): reveal everything from anywhere, and the menu editor.
        command("menubar.revealAll", "Show All Hidden Menu Bar Icons", "Both Hider sections, until you hide them again · 숨긴 아이콘 모두 보기", "chevron.left.2",
                keywords: "hider hidden bar reveal show all icons 숨김 해제 전체 펼치기 메뉴바") { MenuBarHider.shared.expand(all: true) }
        command("menubar.editMenu", "Edit AOM Menu", "AOM's right-click menu and click panel, in your order · 메뉴 편집", "slider.horizontal.below.rectangle",
                keywords: "status menu panel customize reorder quick actions 메뉴 편집 순서 상태 메뉴") { AOMMenuEditorNavigation.open() }
        // 7.6 (Codex SEC04): aom://trigger links ask again.
        command("links.forget", "Forget Link Permissions", "aom:// links ask again before running an automation · 링크 권한 초기화", "link.badge.plus",
                keywords: "aom link url scheme trigger permission allow reset 링크 권한") { AOMLinkConsent.forgetAll() }
        // 7.5 (Codex F03, F07, F08): the Files module's comparison and archive windows.
        command("files.tool.comparePDFs", "Compare PDFs", "Two PDFs side by side, pages linked · PDF 비교", "rectangle.split.2x1",
                keywords: "compare pdf diff side by side contract draft 비교 대조 계약서") { AOMFileToolsLauncher.comparePDFs() }
        command("files.tool.compareFolders", "Compare Folders", "What one folder has that the other doesn't, then copy it · 폴더 비교", "folder.badge.questionmark",
                keywords: "compare folders sync backup external drive missing files diff 폴더 비교 동기화 백업 누락") { AOMFileToolsLauncher.compareFolders() }
        command("files.tool.zipExtract", "Extract from ZIP", "Search a ZIP and take out only the files you pick · 압축 일부 풀기", "doc.zipper",
                keywords: "unzip archive extract selected files zip 압축 풀기 압축해제 일부") { AOMFileToolsLauncher.openZip() }
        // 7.12 (Codex 30-app #1): saved file searches by their names.
        items += savedSearchRootItems()
        // 7.12 (Codex NEW-1): each Drop Shelf by its name, pinned shelves first.
        // One unnamed Default Shelf stays under "Show Drop Shelf" only.
        let shelves = FilesShelfStore.shared.shelves
        for (rank, shelf) in shelves.enumerated() where shelves.count > 1 || shelf.name != FilesShelfLibrary.defaultName {
            let count = shelf.items.count
            command("files.shelf.\(shelf.id.uuidString)", "\(shelf.name)",
                    "Drop Shelf · \(count == 1 ? "1 file" : "\(count) files")\(shelf.pinned ? " · pinned" : "") · 보관함",
                    shelf.pinned ? "pin" : "tray.full",
                    keywords: "drop shelf dropover yoink files 보관함 선반 파일 모음 \(rank == 0 ? "last used" : "")",
                    primaryTitle: "Open Shelf") { FilesShelfPanelController.shared.show(shelf: shelf.id) }
        }
        command("capture.area", "Capture Area", "Drag a region to capture · 영역 캡처", "viewfinder",
                keys: captureKeys(.captureArea),
                keywords: "screenshot region selection cleanshot 영역 화면 캡처 스크린샷 부분 찍기") { CaptureCoordinator.shared.captureArea() }
        command("capture.window", "Capture Window", "Pick a window to capture · 창 캡처", "macwindow",
                keys: captureKeys(.captureWindow),
                keywords: "screenshot window 창 화면 캡처 스크린샷 찍기") {
            CaptureCoordinator.shared.captureWindowInteractive()
        }
        command("capture.fullscreen", "Capture Full Screen", "The display under the pointer · 전체 화면 캡처", "display",
                keys: captureKeys(.captureFullscreen),
                keywords: "screenshot whole screen display 전체 화면 캡처 스크린샷 찍기") {
            CaptureCoordinator.shared.captureFullscreen()
        }
        command("capture.text", "Capture Text", "Recognize text in a region and copy it · 글자 복사", "text.viewfinder",
                keys: captureKeys(.ocr),
                keywords: "ocr text recognize copy 글자 텍스트 인식 추출 복사 문자 캡처") {
            CaptureCoordinator.shared.captureText()
        }
        command("capture.text.review", "Review Text Before Copying", "Inspect and edit screen text before copying · 검토 후 글자 복사", "text.viewfinder",
                keywords: "ocr review edit numbers text 인식 글자 검토 숫자 교정 복사") {
            CaptureCoordinator.shared.reviewTextBeforeCopying()
        }
        // 9.6: a word in what the front window shows, pictures and videos too.
        command("screen.find", "Find on Screen", "Mark a word in the window in front, even in a picture · 화면에서 찾기", "text.magnifyingglass",
                keywords: "find search text word highlight screen window ocr picture image video 화면 찾기 검색 글자 단어 표시") { ScreenFind.shared.toggle() }
        // 9.4: a table as cells.
        command("capture.table", "Copy Table", "Select a table on the screen and get its cells · 표 복사", "tablecells",
                keywords: "table cells spreadsheet excel numbers csv tsv markdown ocr 표 엑셀 넘버스 시트 셀 칸") {
            CaptureCoordinator.shared.captureTable()
        }
        command("capture.table.clipboard", "Copy Table from Clipboard Image", "The table in the picture you copied · 복사한 그림의 표", "tablecells.badge.ellipsis",
                keywords: "table cells spreadsheet excel csv 표 엑셀 그림 이미지") {
            CaptureCoordinator.shared.copyTableFromClipboardImage()
        }
        command("capture.phone", "Scan with iPhone", "Paper into your captures with the iPhone’s camera · 아이폰으로 스캔", "iphone.gen3",
                keywords: "continuity camera scanner document paper ipad photo 아이폰 스캔 스캐너 문서 종이 카메라") { AOMFileToolsLauncher.scanWithPhone() }
        command("capture.record", "Record Screen", "Start a screen recording · 화면 녹화", "record.circle",
                keys: captureKeys(.recordScreen),
                keywords: "record video gif screencast 화면 녹화 동영상 영상 찍기") {
            ScreenRecordingService.shared.promptAndStartRecording()
        }
        command("clipboard.shelf", "Open Clipboard Shelf", "Find and paste a copied item · 클립보드 기록", "doc.on.clipboard",
                keys: ClipboardShortcuts.shared.shortcut(for: .history)?.displayString,
                keywords: "clipboard history paste shelf 클립보드 기록 보관함 붙여넣기 복사한 것") {
            ClipboardPanelController.shared.show()
        }
        command("clipboard.rules", "Copy Rules", "What happens by itself when you copy: clean up, run an automation · 복사 규칙", "arrow.triangle.branch",
                keywords: "clipboard rule automatic clean text link tracking automation 복사 규칙 자동 정리 클립보드 링크 추적 제거") {
            AppDelegate.current?.showMainWindow(on: .clipboard)
            CopyRuleStore.shared.showsSheet = true
        }
        let source = session.target?.name
        let linkSubtitle = source.map { "From \($0): Markdown, rich text and the URL" } ?? "Markdown, rich text and the URL"
        command("links.copyCurrent", "Copy Link to Current Item", linkSubtitle + " · 현재 항목 링크 복사", "link.badge.plus", keywords: "link url markdown page tab file 링크 주소 복사 현재 페이지 마크다운", primaryTitle: "Copy Link",
                secondaries: [
                    PaletteAction(title: "Copy as Markdown", symbol: "text.badge.checkmark") { close(); session.copyLink(style: .markdown) },
                    PaletteAction(title: "Copy URL", symbol: "link") { close(); session.copyLink(style: .plainURL) },
                ]) {
            session.copyLink(style: .rich)
        }
        if let app = source {
            command("menus.shortcuts", "Show Keyboard Shortcuts for \(app)", "Every menu shortcut in \(app), grouped by menu · 단축키 보기",
                    "command.square", keywords: "cheatsheet keys menu 단축키 보기 목록 메뉴", primaryTitle: "Show") {
                PaletteShortcutSheet.shared.showForPreviousApp()
            }
        }
        command("diagnostics.shortcut.explain", "Explain This Shortcut", "Observe one AOM binding for 20 seconds · 단축키 실행 진단", "questionmark.diamond",
                keywords: "shortcut gesture automation collision conflict diagnostics 단축키 충돌 진단 제스처 자동화") { ShortcutExplanationView.show() }
        let holdOn = PaletteShortcutSheet.shared.isEnabled
        command("menus.holdCommand", holdOn ? "Turn Off Hold ⌘ for Shortcuts" : "Turn On Hold ⌘ for Shortcuts",
                "Hold ⌘ in any app to see its menu shortcuts · ⌘ 길게 눌러 단축키 보기", "command",
                keywords: "cheatsheet shortcuts keyboard hold 단축키 보기 목록 길게 누르기") {
            PaletteShortcutSheet.shared.setEnabled(!holdOn)
            GestureHUD.shared.show(title: holdOn ? "Hold ⌘ Off" : "Hold ⌘ On",
                                   detail: holdOn ? nil : "Hold ⌘ for \(PaletteShortcutSheet.shared.holdDescription) to see an app's shortcuts.")
        }
        command("window.left", "Tile Window Left Half", "Move the front window to the left half · 창 왼쪽 절반", "rectangle.lefthalf.filled",
                keywords: "snap left half rectangle magnet 창 왼쪽 절반 반 나누기 분할 2분할") {
            ActionExecutor.executeAction(TriggerAction(actionType: .snapWindowLeft))
        }
        command("window.right", "Tile Window Right Half", "Move the front window to the right half · 창 오른쪽 절반", "rectangle.righthalf.filled",
                keywords: "snap right half rectangle magnet 창 오른쪽 절반 반 나누기 분할 2분할") {
            ActionExecutor.executeAction(TriggerAction(actionType: .snapWindowRight))
        }
        command("window.maximize", "Maximize Window", "Fill the visible screen · 창 최대화", "arrow.up.left.and.arrow.down.right",
                keywords: "full screen zoom fill 창 최대화 꽉 채우기 크게") {
            ActionExecutor.executeAction(TriggerAction(actionType: .maximizeWindow))
        }
        // 6.5: the tiling layouts that already exist, runnable from a search
        // (only while searching, so the browsing list stays short).
        if isSearching {
            for layout in Self.windowLayouts + Self.windowNeighbors {
                command("window.\(layout.id)", layout.title, layout.subtitle, layout.type.iconName, keywords: layout.keywords) {
                    ActionExecutor.executeAction(TriggerAction(actionType: layout.type))
                }
            }
        }
        // 9.4: apps, windows, tabs, folders and documents as a scene.
        command("scene.saveOpen", "Save What’s Open", "Apps, windows, tabs and folders as a scene · 지금 작업 저장", "square.and.arrow.down.on.square",
                keywords: "scene workspace session restore resume tabs windows 장면 작업 저장 이어 하기 창 탭 복원") { AOMFileToolsLauncher.saveWhatsOpen() }
        command("window.switcher", "Window Switcher", "Every window with thumbnails, like AltTab · 창 전환", "rectangle.stack",
                keys: captureKeys(.windowSwitcher),
                keywords: "alttab switch windows expose 창 전환 바꾸기 모든 창 목록") {
            WindowSwitcherController.shared.show()
        }
        command("window.pinFront", "Pin Front Window", "Keep the front window on top · 창 맨 위 고정", "pin",
                keys: captureKeys(.togglePinFrontWindow),
                keywords: "always on top float pin 창 고정 항상 위 맨 위 띄우기") {
            ActionExecutor.executeAction(TriggerAction(actionType: .togglePinFrontWindow))
        }
        command("window.unpinAll", "Unpin All Windows", "Remove every live window pin · 창 고정 모두 풀기", "pin.slash",
                keywords: "pin float top 창 고정 해제 풀기 모두") {
            ActionExecutor.executeAction(TriggerAction(actionType: .unpinAllWindows))
        }
        let awake = KeepAwakeService.shared
        let rules = KeepAwakeRules.shared
        // The toggle keeps its ID and keys; running, it is "Turn Off" (지금 종료).
        command("system.keepAwake", keepAwakeTitle, keepAwakeSubtitle, "flask",
                keys: captureKeys(.keepAwake),
                keywords: awake.isActive ? "지금 종료 끄기 stop caffeine 잠자기 방지" : "잠자기 방지 카페인 caffeine amphetamine") {
            awake.toggle(minutes: nil, keepDisplay: false)
        }
        // 6.5: durations and the display from ⌘K (KeepingYouAwake's menu).
        // Each replaces a running session: the new assertion first, so a
        // refusal leaves the old one running. 6.7: the whole list is the
        // Keep Awake screen; these three stay findable by name.
        if isSearching {
        command("system.keepAwake.30", "Keep Awake for 30 Minutes", "Then the Mac may sleep again · 30분 잠자기 방지", "timer",
                keywords: "30분 30 minutes 30m caffeine 잠자기") {
            awake.start(minutes: 30, keepDisplay: false)
        }
        command("system.keepAwake.60", "Keep Awake for 1 Hour", "Then the Mac may sleep again · 1시간 잠자기 방지", "timer",
                keywords: "1시간 60분 1 hour 60 minutes caffeine 잠자기") {
            awake.start(minutes: 60, keepDisplay: false)
        }
        command("system.keepAwake.display", "Keep Display On", "The display and the Mac stay awake until turned off · 화면 계속 켜기",
                "sun.max", keywords: "화면 켜기 화면 유지 화면 계속 display screen awake caffeine") {
            awake.start(minutes: nil, keepDisplay: true)
        }
        }
        if rules.whileExternalDisplay {
            // A manual Turn Off lasts until the next display or power change;
            // this one stops the rule itself (자동 규칙 끄기).
            command("system.keepAwake.rule", "Turn Off Keep Awake While a Display Is Connected",
                    "Stops the automatic rule, not just this session · 자동 규칙 끄기", "display.2",
                    keywords: "외장 모니터 자동 규칙 끄기 external display rule keep awake") {
                rules.whileExternalDisplay = false
                GestureHUD.shared.show(title: "Keep Awake Rule Off", detail: "A connected display no longer keeps the Mac awake.")
            }
        }
        command("audio.mixer", "Floating Mixer", "Per-app volume and mute (macOS 14.2+)", "slider.horizontal.3",
                keywords: "app audio mixer 볼륨 믹서") {
            AppAudioMixerService.shared.showPanel()
        }
        let recorded = SoundRecorder.shared.source
        command("system.ssd", "SSD Health", "Life left, the amount written, temperature · SSD 수명과 쓰기량", "internaldrive",
                keywords: "disk smart nvme tbw wear written terabytes drive health ssd 수명 상태 쓰기량 디스크 건강 저장장치") {
            AOMSetupRoute.systemTools.open(part: .disk)
        }
        command("audio.record", "Record the Mac’s Sound", recorded.map { "Stops recording the sound of \($0.name) · 소리 녹음 끝내기" } ?? "All that is played, into a file; no microphone · 맥 소리 녹음",
                recorded == nil ? "record.circle" : "stop.circle.fill", keywords: "record system audio sound file m4a audio hijack 소리 녹음 시스템 사운드 저장") {
            SoundRecorder.shared.toggle(.mac)
        }
        command("audio.record.app", "Record the Front App’s Sound", recorded.map { "Stops recording the sound of \($0.name) · 소리 녹음 끝내기" } ?? "Only what that app plays, into a file · 앱 소리만 녹음",
                recorded == nil ? "record.circle" : "stop.circle.fill", keywords: "record app audio sound file m4a audio hijack 앱 소리 녹음 저장") {
            SoundRecorder.shared.toggleFrontApp()
        }
        // 6.5: HomePod plays nothing while the app's controls work.
        command("audio.reconnect", "Reconnect App Audio",
                "When a HomePod stays silent while the app plays · 홈팟 소리 복구", "arrow.triangle.2.circlepath",
                keywords: "homepod airplay 홈팟 에어플레이 소리 무음 복구 다시 연결 reconnect repair silent") {
            AudioRecovery.reconnect()
        }
        command("audio.restartCoreAudio", "Restart Core Audio…",
                "Silent in every app · asks for a password · 오디오 재시작",
                "waveform.badge.exclamationmark",
                keywords: "coreaudiod core audio homepod airplay 홈팟 오디오 재시작 restart") {
            AudioRecovery.restartCoreAudio()
        }
        command("clipboard.stack.next", "Paste Next in Stack", "Paste the next queued item · 순서대로 붙여넣기",
                "doc.on.clipboard", keywords: "paste stack next 다음 붙여넣기") {
            ClipboardPanelController.shared.pasteNext()
        }
        command("menus.edit", "Floating Menus & Widgets", "Create menus, clocks and variable widgets · 플로팅 메뉴",
                "rectangle.grid.2x2", keywords: "floating menu widget clock 플로팅 메뉴 위젯 시계 만들기 편집") {
            FloatingMenuController.shared.edit()
        }
        func sheet(_ id: String, _ title: String, _ subtitle: String, _ icon: String, keywords: String, _ run: @escaping () -> Void) {
            var item = PaletteItem(id: id, title: title, subtitle: subtitle, icon: icon, section: .commands,
                                   primary: PaletteAction(title: "Edit", effect: .stay, saysDone: false, run: run))
            item.usesCatalogCaption = true
            item.keywords = keywords
            items.append(item)
        }
        sheet("quicklinks.edit", "Edit Quicklinks…", "Keywords that search a site: g Google, n Naver, gh GitHub … · 바로가기 편집", "link.circle",
              keywords: "quicklink bookmark search site 바로가기 빠른 링크 검색어 사이트 편집") { editingQuicklinks = true }
        sheet("links.router", "Link Rules…", "Open links in the right browser or app and remove tracking parameters · 링크 규칙", "arrow.triangle.branch",
              keywords: "browser choose default velja finicky router tracking 링크 규칙 브라우저 고르기 추적 제거") { editingLinkRouter = true }
        // 6.7: Raycast's System Commands are found from the root search too.
        if isSearching {
            items += PaletteSystemCommand.all.map(systemCommandItem)
            items += batteryItems()
            items += PaletteAICommand.all.map(aiCommandItem)
        }
        return items
    }

    func automationCatalogItems() -> [PaletteItem] {
        ActionType.allCases.map { type in
            PaletteItem(id: "action.\(type.rawValue)", title: type.rawValue, subtitle: type.description,
                        icon: type.iconName, section: .commands,
                        primary: PaletteAction(title: "Configure Automation") {
                            close(); showAOM(); appState.createDraft(for: type)
                        })
        }
    }

    private func automationItems() -> [PaletteItem] {
        appState.currentPreset.triggers.map { trigger in
            var keys: String?
            if case .keyboardShortcut(let shortcut) = trigger.input { keys = shortcut.displayString }
            // Never offer a list-level run for Type Text (it could type a stored password).
            var secondaries: [PaletteAction] = []
            if trigger.isEnabled, !trigger.actions.isEmpty, !trigger.aomTypesText {
                secondaries = [PaletteAction(title: "Run Now", symbol: "play") {
                    close()
                    ActionExecutor.executeActions(trigger.actions, fromTrackpad: trigger.input.category == .trackpad,
                                                  triggerID: trigger.id)
                }]
            }
            return PaletteItem(id: "trigger.\(trigger.id.uuidString)", title: trigger.displayName,
                               subtitle: trigger.aomRowDetail, icon: AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category),
                               section: .automations, shortcut: keys,
                               primary: PaletteAction(title: "Open in Editor") {
                                   close()
                                   appState.selectedActivationGroupID = trigger.activationGroupID
                                   if trigger.activationGroupID == nil {
                                       appState.selectedAppTarget = (trigger.appBundleID ?? "").isEmpty ? .allApps
                                           : appState.currentPreset.appTargets.first { $0.bundleID == trigger.appBundleID } ?? .allApps
                                   }
                                   appState.selectedTrigger = trigger
                                   appState.selectedMainTab = .gestures
                                   showAOM()
                               },
                               secondaries: secondaries)
        }
    }

    private func clipboardItems(limit: Int = 20) -> [PaletteItem] {
        clipboardStore.visiblePrefix(limit).map { entry in
            let intent = ClipboardLibraryIntent(entry)
            var item = PaletteItem(
                id: "clipboard.\(entry.id.uuidString)", title: ClipboardVeil.name(entry),
                subtitle: [entry.sourceName, AOMRelativeTime.string(entry.lastCopiedAt)].compactMap { $0 }.aomMetaLine(),
                icon: entry.kind.symbol, section: .clipboard,
                primary: PaletteAction(title: "Copy", symbol: "doc.on.doc") {
                    close(); copyEntry(intent, plainText: false)
                },
                secondaries: entry.kind == .text || entry.kind == .link
                    ? [PaletteAction(title: "Copy as Plain Text", symbol: "textformat", quickRole: .copy) {
                        close(); copyEntry(intent, plainText: true)
                    }]
                    : [])
            item.sourceIntent = .clipboard(intent, shareable: clipText(entry)?.isEmpty == false)
            item.previewURL = Self.previewFile(entry)
            return item
        }
    }

    /// 8.15 (E17): a file clip previews the copied file; other clips have
    /// nothing on disk to preview. 9.2: Quick Look sees whether the file is
    /// still there; up to 300 rows asked the disk with every letter.
    static func previewFile(_ entry: ClipboardEntry) -> URL? {
        guard entry.kind == .file else { return nil }
        return entry.fileURLs.first
    }

    /// A queued action can outlive its row (notably while the panel fades).
    /// Resolve the live version immediately before the synchronous write.
    func currentClip(_ intent: ClipboardLibraryIntent) -> ClipboardEntry? {
        guard let entry = intent.resolve(clipboardStore.entries.first { $0.id == intent.id }) else {
            GestureHUD.shared.show(title: "Clip Unavailable", detail: "The clip changed or expired. Select it again.", kind: .failure)
            return nil
        }
        return entry
    }

    @discardableResult
    func copyEntry(_ intent: ClipboardLibraryIntent, plainText: Bool) -> Bool {
        guard let entry = currentClip(intent) else { return false }
        do {
            _ = try clipboardStore.write(entryIDs: [entry.id], plainText: plainText)
            return true
        } catch {
            GestureHUD.shared.show(title: "Couldn't Copy", detail: error.localizedDescription, kind: .failure)
            return false
        }
    }

    static func currentCapture(_ key: CaptureReadingKey, in entries: [CaptureHistoryEntry]) -> CaptureHistoryEntry? {
        // 9.3.1: wherever it stands. Only the first six were looked at, and the
        // Captures scope lists thirty: Edit and Copy of the others always said
        // that the capture had changed.
        guard let current = entries.first(where: { $0.id == key.id }),
              CaptureReadingKey(current) == key else { return nil }
        return current
    }

    private func selectedCapture(_ key: CaptureReadingKey) -> CaptureHistoryEntry? {
        close()
        guard let current = Self.currentCapture(key, in: captureHistory.entries) else {
            GestureHUD.shared.show(title: "Capture Unavailable", detail: "The capture changed. Select it again.", kind: .failure)
            return nil
        }
        return current
    }

    private func captureItems(limit: Int = 6) -> [PaletteItem] {
        captureHistory.entries.prefix(limit).map { capture in
            let key = CaptureReadingKey(capture)
            let canCopy = capture.kind != .videoRecording || capture.hasExternalCopy
            var item = PaletteItem(
                id: "capture.\(capture.id.uuidString)", title: capture.displayName,
                subtitle: "\(Int(capture.pixelSize.width))×\(Int(capture.pixelSize.height)) · \(AOMRelativeTime.string(capture.capturedAt))",
                icon: capture.kind == .videoRecording ? "film" : "photo", section: .captures,
                primary: PaletteAction(title: "Edit") {
                    guard let current = selectedCapture(key) else { return }
                    CaptureItemActions.edit(current)
                },
                secondaries: canCopy ? [PaletteAction(title: "Copy", symbol: "doc.on.doc", quickRole: .copy) {
                    guard let current = selectedCapture(key) else { return }
                    CapturePreviewActions.copyReporting(current, includeVerifiedFile: true, isCurrent: {
                        Self.currentCapture(key, in: captureHistory.entries) != nil
                    }) { failure in
                        if let failure { GestureHUD.shared.show(title: "Couldn't Copy", detail: failure, kind: .failure) }
                    }
                }] : [])
            item.sourceIntent = .capture(key)
            return item
        }
    }

    /// Validate after any panel fade, not on each key press and not before
    /// a delayed dismissal. Copy Path and Send To carry text; they do not
    /// open the file. A deliberate Finder selection is the manual fallback.
    private func activateFile(_ file: PaletteFile, owner: PaletteRecentFiles?, revealing: Bool) {
        func run() {
            if host == .window { close() }
            if revealing { AOMFileOpening.show([file.url]) }
            else { AOMFileOpening.open([file.url]) }
        }
        guard let target = file.latest else { run(); return }
        guard !PresetManager.isUIPreview, let owner, owner.contains(target) else { return }
        let presentation = AOMLauncherController.shared.presentation
        let source = host == .window ? resultsCache.key : nil
        let selection = host == .window ? selectedID : nil
        Task { @MainActor in
            let check = await target.check()
            guard !Task.isCancelled, owner.contains(target),
                  AOMLauncherController.shared.presentation == presentation else { return }
            if host == .launcher {
                guard !AOMLauncherController.shared.isVisible else { return }
            } else {
                guard isPresented, !showsActions, selectedID == selection, NSApp.modalWindow == nil,
                      results.contains(where: { $0.latestFile === target }), source == resultsCache.key else { return }
            }
            guard check.allows(revealing: revealing) else {
                let detail = check == .reviewOnly ? "Choose Show in Finder to review this file."
                    : "The file changed or moved. Reopen the launcher to refresh."
                if host == .launcher { GestureHUD.shared.show(title: "File not opened", detail: detail, kind: .failure) }
                else { screens.show(detail) }
                return
            }
            run()
        }
    }

    private func fileItem(_ file: PaletteFile, id: String, title: String? = nil) -> PaletteItem {
        let folder = (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        // The launcher has already removed its hosting view by the time the
        // action runs. Hold the original lookup, not an unmounted StateObject.
        let owner = file.latest == nil ? nil : recentFiles
        let reveal = PaletteAction(title: "Show in Finder", symbol: "folder", quickRole: .reveal) {
            activateFile(file, owner: owner, revealing: true)
        }
        let copy = PaletteAction(title: "Copy Path", symbol: "doc.on.doc") {
            close(); copyToClipboard(file.url.path, announce: "File path")
        }
        let reviewOnly = file.latest?.needsReview == true
        let primary = reviewOnly ? reveal : PaletteAction(title: "Open", symbol: "arrow.up.forward.app") {
            activateFile(file, owner: owner, revealing: false)
        }
        var item = PaletteItem(id: id, title: title ?? file.name,
                           subtitle: title == nil ? folder : file.name, icon: "doc", section: .recentFiles,
                           primary: primary, secondaries: reviewOnly ? [copy] : [reveal, copy],
                           accessory: AOMRelativeTime.string(file.date), iconPath: file.url.path)
        item.sourceIntent = file.latest.map(SourceIntent.latest)
        item.sendText = file.url.path
        // A recent file that may have been replaced is only shown in Finder.
        if !reviewOnly { item.previewURL = file.url }
        return item
    }

    private func recentFileItems() -> [PaletteItem] {
        var items: [PaletteItem] = []
        if let download = recentFiles.latestDownload {
            items.append(fileItem(download, id: "files.latestDownload", title: "Latest Download"))
        }
        if let screenshot = recentFiles.latestScreenshot {
            items.append(fileItem(screenshot, id: "files.latestScreenshot", title: "Latest Screenshot"))
        }
        let needle = PaletteFuzzy.Query(trimmed)
        let recent = recentFiles.recent.lazy.filter { file in
            guard let needle else { return !isSearching }
            return PaletteFuzzy.score(needle, text: file.name) != nil
        }.prefix(isSearching ? 6 : 5)
        items += recent.map { fileItem($0, id: "files.recent.\($0.url.path)") }
        return items
    }

    private func navigationItems() -> [PaletteItem] {
        // 7.42 (U-01): sidebar order and the shortcut the View menu really
        // uses; `shortcutKey` followed declaration order, so eight pages
        // showed another page's ⌘ number here.
        var items = AOMMainTab.displayOrder.map { tab in
            var item = PaletteItem(id: "go.\(tab.rawValue)", title: tab.title, subtitle: tab.subtitle,
                                  icon: tab.sidebarSymbol, section: .navigation,
                                  shortcut: tab.pageShortcutLabel,
                                  primary: PaletteAction(title: "Open", opensOnHangulCommit: true) { close(); appState.selectedMainTab = tab; showAOM() })
            item.keywords = tab.discoveryKeywords
            item.identity = tab.identity
            return item
        }
        items += SettingsCategory.allCases.map { category in
            var item = PaletteItem(id: "settings.\(category.rawValue)", title: "\(category.title) Settings",
                        subtitle: "Settings › \(category.title)", icon: category.symbol, section: .navigation,
                        primary: PaletteAction(title: "Open Settings", opensOnHangulCommit: true) { close(); AOMSettingsLink.open(category) })
            item.keywords = category.discoveryKeywords
            item.identity = category.identity
            return item
        }
        items += LauncherTool.entries.map { tool in
            var item = PaletteItem(id: tool.id, title: tool.title, subtitle: tool.subtitle, icon: tool.symbol,
                                   section: .commands, primary: PaletteAction(title: "Open", effect: .push(.tool(tool))) {})
            item.aliases = tool.aliases
            item.usesCatalogCaption = true
            return item
        }
        var settings = PaletteItem(id: "go.settings", title: "Settings", subtitle: "Open All of MacOS Settings · 설정",
                                   icon: "gearshape", section: .navigation, shortcut: "⌘,",
                                   primary: PaletteAction(title: "Open", opensOnHangulCommit: true) { close(); openAOMSettings() })
        settings.usesCatalogCaption = true
        settings.keywords = "preferences options 설정 환경설정 환경 설정"
        items.append(settings)
        return items
    }

    // BTT / Raycast launcher: installed apps, plus running apps elsewhere
    // (an external volume, Downloads). 6.5: Hide, Quit, Force Quit… and
    // Uninstall… after Show in Finder, so ↩ and ⌘↩ never change meaning.
    /// With the running ones' keys: one look at the running apps for both.
    func listedApps() -> (apps: [PaletteApplications.App], runningKeys: Set<String>) {
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        return (PaletteApplications.listed(running: running.compactMap { $0.activationPolicy == .regular ? $0.bundleURL : nil }),
                PaletteAppControl.runningKeys(running))
    }

    /// 7.37 (F3): the last complete snapshot plus running apps — no disk
    /// access while typing; installed apps join when the first scan lands.
    private func applicationItems() -> [PaletteItem] {
        let (apps, runningKeys) = listedApps()
        var visible = Self.visibleApps(query: trimmed, apps: apps, runningKeys: runningKeys)
        let aliasNeedle = isSearching ? LauncherAliasStore.canonical(trimmed) : ""
        if !aliasNeedle.isEmpty, let aliasID = aliasStore.aliases.first(where: { $0.value == aliasNeedle })?.key,
           aliasID.hasPrefix("app."), let aliased = apps.first(where: { "app.\($0.url.path)" == aliasID }),
           !visible.contains(aliased) {
            visible.insert(aliased, at: 0)
            if visible.count > 8 { visible.removeLast() }
        }
        return visible.map { applicationItem($0, runningKeys: runningKeys) }
    }

    /// An explicit click on Apps can browse running apps without a query.
    /// Use snapshot keys and allocate icons and commands only for visible rows.
    static func visibleApps(query: String, apps: [PaletteApplications.App], runningKeys: Set<String>) -> [PaletteApplications.App] {
        if !PaletteSearch.trimmedQuery(query).isEmpty { return PaletteApplications.matching(query, in: apps) }
        return apps.filter { runningKeys.contains(PaletteApplications.key(for: $0.url)) }
    }

    /// 6.7 (report L3): apps picked from a search come back under
    /// Suggestions in the empty launcher, as the commands always did.
    private func suggestedApplicationItems() -> [PaletteItem] {
        let (apps, runningKeys) = listedApps()
        let byID = Dictionary(apps.map { ("app.\($0.url.path)", $0) }, uniquingKeysWith: { first, _ in first })
        let picked = LauncherFavorites.shared.applicationIDs(among: Array(byID.keys), knowledge: PaletteKnowledgeStore.shared.knowledge)
        return picked.compactMap { byID[$0] }.map { applicationItem($0, runningKeys: runningKeys) }
    }

    private func applicationItem(_ app: PaletteApplications.App, runningKeys: Set<String>) -> PaletteItem {
        let key = PaletteApplications.key(for: app.url)
        let bundleID = PaletteApplications.bundleID(for: app.url)
        let isRunning = runningKeys.contains(key)
        let secondaries = PaletteAppControl.commands(isRunning: isRunning, bundleID: bundleID, path: key).map { command in
            appCommandAction(command, app: app)
        }
        var item = PaletteItem(id: "app.\(app.url.path)", title: app.name, subtitle: app.url.deletingLastPathComponent().path,
                           icon: "app", section: .applications,
                           primary: PaletteAction(title: "Open", symbol: "arrow.up.forward.app", opensOnHangulCommit: true) {
                               close(); AOMFileOpening.launch(app.url)
                           },
                           secondaries: secondaries, accessory: isRunning ? "Running" : nil,
                           iconPath: app.url.path, secondaryLimit: .max)
        if !app.others.isEmpty {
            item.aliases = app.others
            item.keywords = app.others.joined(separator: " ")
        }
        return item
    }

    /// 6.7: Force Quit… asks in the panel and Uninstall… opens the review in
    /// the panel (the Codex spec, test 14); the rest close it as before.
    private func appCommandAction(_ command: PaletteAppControl.Command, app: PaletteApplications.App) -> PaletteAction {
        switch command {
        case .uninstall:
            return PaletteAction(title: command.title, symbol: command.symbol, effect: .push(.uninstallReview(app.url))) {}
        case .forceQuit:
            return PaletteAction(title: command.title, symbol: command.symbol, effect: .stay, isDestructive: true) {
                confirmForceQuit(PaletteAppControl.instances(of: app.url), name: app.name, path: PaletteAppControl.installedKey(app.url))
            }
        default:
            return PaletteAction(title: command.title, symbol: command.symbol,
                                 quickRole: command == .showInFinder ? .reveal : nil) { runAppCommand(command, app: app) }
        }
    }

    private func runAppCommand(_ command: PaletteAppControl.Command, app: PaletteApplications.App) {
        close()
        switch command {
        case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting([app.url])
        case .hide: PaletteAppControl.hide(app.url, name: app.name)
        case .quit: PaletteAppControl.quit(app.url, name: app.name)
        case .forceQuit, .uninstall: break
        }
    }

    /// Force Quit inside the panel: the app's name and copy in the question,
    /// Cancel selected, and the same instances checked again on confirm.
    func confirmForceQuit(_ instances: [NSRunningApplication], name: String, path: String?) {
        let targets = instances.filter { !$0.isTerminated && !PaletteAppControl.isProtected($0.bundleIdentifier) }
        guard !targets.isEmpty else {
            screens.show("\(name) isn't running")
            return
        }
        let place = path.map { (URL(fileURLWithPath: $0).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
        let count = targets.count > 1 ? " (\(targets.count) instances)" : ""
        confirm(PaletteConfirmation(
            title: "Force Quit “\(name)”\(count)?",
            message: "\(name)\(place.map { " from \($0)" } ?? "") closes at once. Unsaved changes in it are lost.",
            confirmTitle: "Force Quit \(name)", symbol: "exclamationmark.octagon.fill") {
            let sent = targets.filter { target in
                !target.isTerminated && target.bundleURL?.standardizedFileURL.path == path && target.forceTerminate()
            }
            GestureLog.shared.logFromAnyThread("Force quit \(name) from the launcher (\(sent.count) of \(targets.count))", level: .action)
            guard !sent.isEmpty else { announce("\(name) had already quit or changed; nothing was force quit"); return }
            announce("Force quitting \(name)…")
            // forceTerminate() can return before the process ends (Codex review K3).
            Self.whenTerminated(sent, triesLeft: 30) { ended in
                announce(ended ? "\(name) was force quit" : "\(name) is still running after Force Quit")
            }
        })
    }

    func menuItems() -> [PaletteItem] {
        guard let target = session.target else { return [] }
        switch session.menu {
        case .ready(let snapshot):
            let appIcon = target.bundleID.flatMap(AOMIconCache.app)
            return PaletteMenuSearch.results(snapshot.items, query: trimmed, limit: 8).map { item in
                PaletteItem(id: "menu.\(item.id)", title: item.title, subtitle: item.path.joined(separator: " › "),
                            icon: "filemenu.and.selection", section: .menuItems, shortcut: item.shortcut,
                            primary: PaletteAction(title: "Choose in \(target.name)", symbol: "cursorarrow.click") {
                                close(); session.choose(item)
                            },
                            accessory: item.isEnabled ? (item.isChecked ? "On" : nil) : "Unavailable",
                            image: appIcon, isDimmed: !item.isEnabled)
            }
        case .failed(.notTrusted):
            return [PaletteItem(id: "menu.permission", title: "Allow Accessibility to Search \(target.name) Menus",
                                subtitle: "Menu search reads the menu bar through Accessibility", icon: "hand.raised",
                                section: .menuItems, primary: PaletteAction(title: "Open Settings") {
                                    close()
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }, placement: .fallback)]
        case .idle, .loading, .failed(.unreadable):
            return []
        }
    }

    private func bookmarkItems() -> [PaletteItem] {
        var items = PaletteBookmarkSearch.results(session.bookmarks, query: trimmed, limit: 8).map { bookmark in
            let place = [bookmark.url.host, bookmark.folderPath.isEmpty ? nil : bookmark.folderPath].compactMap { $0 }
                .aomMetaLine()
            return PaletteItem(id: "bookmark.\(bookmark.id)", title: bookmark.title, subtitle: place, icon: "bookmark",
                               section: .bookmarks,
                               primary: PaletteAction(title: "Open in \(bookmark.browser.name)", symbol: "arrow.up.forward.app") {
                                   close(); PaletteBookmarkOpener.open(bookmark)
                               },
                               secondaries: [
                                   PaletteAction(title: "Copy URL", symbol: "doc.on.doc", quickRole: .copy) {
                                       close(); copyToClipboard(bookmark.url.absoluteString, announce: bookmark.url.absoluteString)
                                   },
                                   PaletteAction(title: "Copy as Markdown", symbol: "text.badge.checkmark") {
                                       close()
                                       let link = PaletteLink(title: bookmark.title, url: bookmark.url)
                                       PaletteLinkFormat.write([link], style: .markdown)
                                       GestureHUD.shared.show(title: "Copied", detail: PaletteLinkFormat.markdown(link))
                                   },
                               ],
                               accessory: bookmark.profileName, image: AOMIconCache.app(bookmark.browser.bundleID))
        }
        if session.safariAccess == .needsFullDiskAccess, trimmed.count >= 2 {
            items.append(PaletteItem(id: "bookmark.safari.permission", title: "Allow Full Disk Access to Search Safari Bookmarks",
                                     subtitle: "Safari keeps bookmarks in a folder only Full Disk Access can read",
                                     icon: "lock.shield", section: .bookmarks,
                                     primary: PaletteAction(title: "Open Settings") {
                                         close(); NSWorkspace.shared.open(PaletteBookmarkOpener.fullDiskAccessURL)
                                     }, placement: .fallback))
        }
        return items
    }

    private func fallbackItems(searchesWeb: Bool) -> [PaletteItem] {
        var items: [PaletteItem] = []
        // Only explicitly selecting this row sends the query from root search.
        // 7.41 (UI/UX review L1): built here, listed last (`fallbackOrder`).
        let question = trimmed
        items.append(PaletteItem(id: "fallback.ai", title: "Ask \(ai.model.title) “\(question)”",
                                 subtitle: "Sends this text to \(ai.model.title)", icon: AOMSymbol.ask, section: .fallback,
                                 primary: PaletteAction(title: "Ask \(ai.model.title)", symbol: AOMSymbol.ask, effect: .stay) { askAI(question) },
                                 placement: .fallback))
        if searchesWeb {
            for keyword in ["g", "n"] {
                guard let link = quicklinks.links.first(where: { $0.isEnabled && $0.keyword == keyword }),
                      let url = PaletteQuicklinks.url(for: link, query: trimmed) else { continue }
                items.append(PaletteItem(id: "fallback.\(keyword)", title: "Search \(link.name) for “\(trimmed)”",
                                         subtitle: url.host ?? "", icon: "magnifyingglass", section: .fallback,
                                         primary: PaletteAction(title: "Open", symbol: "arrow.up.forward.app") {
                                             close(); NSWorkspace.shared.open(url)
                                         }, placement: .fallback, accessory: link.keyword))
            }
        }
        items.append(fileSearchItem())
        return Self.fallbackOrder(items)
    }

    private func fileSearchItem() -> PaletteItem {
        let text = trimmed
        return PaletteItem(id: "files.search", title: "Search Files for “\(text)”",
                                 subtitle: AOMExtras.isOn(.fileNames) ? "Every name on this Mac, hidden ones too" : "Spotlight results on this Mac", icon: "doc.text.magnifyingglass", section: .files,
                                 primary: PaletteAction(title: "Search Files", effect: .push(.tool(.files(text)))) {},
                                 placement: .fallback)
    }

    /// Searching ranks one flat list; menus, bookmarks and files are capped
    /// by their own searches before they get here.
    /// 6.5: built once per query and change of a source, not on every
    /// hover or arrow key (each rebuild ranked every row, the apps and, while
    /// searching, all 242 actions).
    var results: [PaletteItem] {
        let route = navigation.current
        return resultsCache.items(for: .init(query: query, refresh: refreshToken, generation: generation,
                                             route: route,
                                             scope: route == nil ? searchScope : .all,
                                             favoritesRevision: route == nil ? launcherFavorites.revision : 0)) {
            let items: [PaletteItem]
            if let route {
                switch route {
                case .confirm: items = confirmationItems()
                // The field is the composer here, not a filter.
                case .ai: items = aiItems()
                // The main window's matcher (body text, from:, type:), not titles only.
                case .clipboard: items = clipboardHistoryItems()
                // Results and progress rows are never filtered away (Codex review U4).
                case .uninstallReview where screens.uninstall?.phase != .review: items = uninstallReviewItems()
                // 7.2: here the field is the search (brew search, Spotlight, names) or an input.
                case .tool(let tool) where tool.takesQuery: items = toolItems(tool)
                case .emoji: items = emojiItems()
                case .symbols: items = symbolItems()
                case .contacts: items = contactItems()
                case .hotkey, .hotkeyFinder, .newSnippet, .scriptArgument, .snippetArguments, .saveSearch, .availability,
                     .clipboardDiff: items = routeItems(route)
                // 7.3: loading, error and "Show More" rows stay while typing.
                case .folder(let url):
                    let rows = folderItems(url)
                    let fixed: Set<String> = ["folder.loading", "folder.error"], last: Set<String> = ["folder.more", "folder.rest"]
                    items = rows.contains { fixed.contains($0.id) } ? rows
                        : PaletteSearch.filtered(rows.filter { !last.contains($0.id) }, query: query) + rows.filter { last.contains($0.id) }
                default: items = PaletteSearch.filtered(routeItems(route), query: query)
                }
            } else if slashedName != nil {
                items = data.files.map { fileRow($0, group: nil) }
            } else {
                let gated = AOMModuleSwitches.gatedCatalog(allItems, isSearching: isSearching,
                                                    mark: { $0.accessory = "Off" }, turnOnRow: moduleTurnOnRow)
                var knowledge = PaletteKnowledgeStore.shared.knowledge
#if DEBUG || AOM_INTERNAL_PREVIEWS
                if LauncherFavoritesPreview.enabled { knowledge = LauncherFavoritesPreview.knowledge }
#endif
                let ranked = LauncherFavorites.shared.results(for: gated, query: query, scope: searchScope,
                                                              knowledge: knowledge, switches: .shared)
                // 9.0-f: a typed Quick Key puts every row that has it first.
                let keyed = isSearching ? quickKeys.quickKeys.ids(matching: trimmed) : []
                items = Self.promotingKeys(keyed, ranked: ranked, pool: gated) { quickKeys.key(for: $0) }
            }
            screens.remember(items.map(\.id))
            return items
        }
    }

    /// No typed key means no need to copy the entire enabled catalog.
    static func promotingKeys(_ ids: [String], ranked: [PaletteItem], pool: [PaletteItem],
                              key: (String) -> String?) -> [PaletteItem] {
        guard !ids.isEmpty else { return ranked }
        return AOMQuickKeys.lift(ranked, from: pool.filter { !$0.isDimmed }, matching: ids,
                                 id: \.id, mark: { $0.quickKey = key($0.id) })
    }

    /// The list, and the rows it keeps from letter to letter, made again.
    func remakeRows() {
        generation &+= 1
        fixedGeneration &+= 1
    }

    func sourcesChanged() {
        // After the change lands (objectWillChange fires before it).
        DispatchQueue.main.async { remakeRows() }
    }

    /// Runs one of a row's actions and lets ⌘K learn the pick. In the
    /// launcher the panel goes first and, unless the row opens AOM itself,
    /// the app that was in front is active again when the action runs.
    func perform(_ action: PaletteAction?, of item: PaletteItem) {
        guard let action, !item.isDimmed else { return }
        // Editing the list neither invokes its item nor trains suggestions.
        if case .editFavorite(_, let revision) = action.effect {
            guard revision == launcherFavorites.revision else { return }
            action.run()
            return
        }
        if navigation.isRoot, item.group == LauncherFavorites.heading,
           !LauncherFavorites.allows(item, switches: .shared) {
            actionTarget = nil
            sourcesChanged()
            return
        }
        if let target = item.latestFile, !recentFiles.contains(target) {
            actionTarget = nil
            screens.show("The latest file changed. Select it again.")
            return
        }
        let handoff: LauncherClipboardSend?
        if case .sending(let ticket)? = item.sourceIntent {
            guard ticket == sendingClip, navigation.current == .sendTo(ticket.route),
                  ticket.resolve(in: clipboardStore) != nil else {
                actionTarget = nil
                screens.show(LauncherClipboardSend.unavailable)
                sourcesChanged()
                return
            }
            handoff = ticket
        } else {
            handoff = nil
        }
        if let editor = action.inlineEditor {
            beginInlineActionEditor(editor, item: item)
            return
        }
        // 7.11: a row that closes the launcher sends the next open back to the root.
        if host == .launcher, case .close = action.effect { AOMLauncherController.shared.resetOnNextOpen() }
        // ⌘K learns root picks only: a row inside a screen (an app to kill,
        // a confirmation) never becomes the default for a similar search.
        // 9.6.2: nor what stands after the name of a script that asks for a password.
        let isPrivate = data.scripts.contains { script in
            script.argument?.secure == true && ([script.title] + [aliasStore.aliases[script.id]].compactMap { $0 })
                .contains { trimmed.lowercased().hasPrefix($0.lowercased() + " ") }
        }
        if navigation.isRoot, item.section != .recent, !isPrivate { PaletteKnowledgeStore.shared.record(itemID: item.id, query: query) }
        // 7.2 (report 05 §3-D): the search comes back under Recent searches.
        if navigation.isRoot, isSearching, !isPrivate, item.section != .recent, item.section != .calculator {
            PaletteRecentQueryStore.shared.record(trimmed)
        }
        switch action.effect {
        case .push(.sendTo(let payload)):
            openSendTo(payload, from: item)
            return
        case .push(let route):
            push(route)
            return
        case .editFavorite: return // Handled before recording picks.
        case .stay:
            runKeepingLauncher(action, of: item)
            sourcesChanged()
            return
        case .close:
            break
        }
        if host == .launcher, PaletteLauncherRouting.keepsPanel(item.id) {
            runKeepingLauncher(action, of: item)
            return
        }
        guard host == .launcher else { action.run(); return }
        AOMLauncherController.shared.dismiss(restoringFocus: PaletteLauncherRouting.restoresFocus(id: item.id,
                                                                                                 section: item.section,
                                                                                                 action: action.title)) { [clipboardStore] in
            // The view may be gone. Check the ticket captured while mounted,
            // not a replacement row or an unmounted State property.
            if let handoff, handoff.resolve(in: clipboardStore) == nil {
                GestureHUD.shared.show(title: "Clip Unavailable", detail: LauncherClipboardSend.unavailable, kind: .failure)
                return
            }
            action.run()
        }
    }
}

extension QuickCommandPalette {
    /// 7.41 (UI/UX review L1): when nothing on this Mac matches, the first
    /// fallback is what Return runs. It searches this Mac (Spotlight in the
    /// launcher); the web searches follow; asking the AI, the one that sends
    /// the text away, comes last and must be explicitly selected.
    /// Before, "zzqv91742" left "↩ Ask" as Return's action.
    static func fallbackOrder(_ items: [PaletteItem]) -> [PaletteItem] {
        func rank(_ item: PaletteItem) -> Int {
            switch item.id {
            case "files.search": return 0
            case "fallback.ai": return 2
            default: return 1
            }
        }
        return items.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// The fallbacks' header. When they are the first rows of a search,
    /// nothing on this Mac matched, and the header says that first.
    static func fallbackHeader(leadsResults: Bool, standard: String) -> String {
        leadsResults ? "No Matches on This Mac" : standard
    }
}

extension QuickCommandPalette {
    /// 8.11 (UX-01): a command that leaves the launcher open says what
    /// happened in the footer. If it announced its own result that line
    /// stands; otherwise the footer says the verb and its target were done.
    func runKeepingLauncher(_ action: PaletteAction, of item: PaletteItem) {
        let before = screens.feedbackTicketValue
        let noticeBefore = screens.notice
        action.run()
        guard action.saysDone, navigation.isRoot, host == .launcher, isPresented,
              screens.feedbackTicketValue == before, screens.notice == noticeBefore else { return }
        let subject = Self.footerSubject(verb: action.title, target: item.actionSubject)
        screens.report(.success, LauncherFeedback.fallbackText(verb: subject.verb, target: subject.target))
    }
}
