# AOM 8.3 — 한 줄씩 본 UI 점검

2026-12-16 · 기준 화면: 8.2.0 (build 2026121602) UI 스냅샷 · 결과: 8.3.0 (build 2026121603)

## 1. 어떻게 봤나

- **화면**: 8.2.0의 ui-snapshots(run 49671812635) 13개 탭과 설정·런처·메뉴 막대 패널(w1)을 라이트·다크로 봤다. 문제 13건을 찾았다(A–M).
- **코드**: DESIGN.md 규칙 중 기계로 셀 수 있는 것을 스크립트로 전 Swift 파일(AllOfMacOS/)에 돌렸다.

  | 규칙 | 8.2.0 | 8.3.0 |
  |---|---:|---:|
  | 문장 글자 11 pt 미만 (`.caption`, `.footnote`, `size: <11`) | 0 | 0 |
  | 11 pt 캡션에 `textSecondary`·`.secondary` (DESIGN.md 7.42부터 `textGuide`, 4.5:1) | 같은 줄 93 + 인접 14 | 75줄(41개 파일)을 고침. 남은 32곳은 아이콘 10, 배경 1, 계층형 `.secondary` 21(선택된 행에서 색이 따라 바뀌어 그대로 둠) |
  | 이름 없는 아이콘 전용 버튼·메뉴 | 1 | 0 |
  | 파일 이름이 끝에서 잘림 (`lineLimit(1)`에 `.middle` 없음) | 2 | 0 |
  | UI 문자열의 ASCII `...`·곧은따옴표 | 0 | 0 |
  | `scrollIndicators(.hidden)` | 0 | 0 |
  | `glassEffect` (크롬 전용인지) | 2 (둘 다 크롬) | 2 |

- **외부 레퍼런스**: Exa 에이전트로 139개(15개 범주, 47회 검색)를 모았다. 범주마다 AOM 화면 하나에 대응한다. 목록은 §5.
- **Ghidra**: Oracle의 40앱 데이터셋(aom40-1214)과 승인 보고서 `AOM-40-Ghidra-REA-20261214.md`를 봤다. 동작과 API 이름만 썼다. 코드·상수·문자열은 옮기지 않았다. GPL 앱(AltTab, Thaw, Ice)은 쓰지 않았다. §4.

## 2. 고친 것

| # | 8.2.0에서 본 것 | 8.3.0 | 근거 |
|---|---|---|---|
| A | Audio 인스펙터: "Overdrive 100%, Balance C, and Magic Boost on" 다음 줄에 "EQ off"가 붙어 한 문장처럼 읽힘 | 편집할 수 없는 앱의 저장된 효과를 Volume·Output과 같은 인스펙터 행으로(Overdrive, Balance "Center", Magic Boost, Equalizer). 행 안 요약은 "balance centered … and EQ off" 한 문장 | SoundSource 앱별 옵션(#38), eqMac 보고서 §18(EQ는 장치와 따로 저장) |
| C | System Tools: "Battery & Power" 제목 바로 아래 카드 제목 "Battery & Hardware" | 카드 제목을 없앰. 간격 리터럴(14/20/3)을 토큰으로 | HIG 사이드바·목록(#1, #9) |
| D | "Helper is not bundled in this build" 옆에 누를 수 있는 "Enable Hardware Helper…" | 도우미가 없는 빌드는 Enable·Refresh 버튼을 숨기고 Fans·Edit Fan Curve를 끔. 상태 문구는 도우미가 무엇에 필요한지 말함 | AlDente 보고서 §37(미지원·대기 상태 노출), HIG 메뉴(#3, 못 쓰는 명령은 끔), NN/g 오류 문구(#112) |
| E | Sensors: 메뉴 막대 센서 팝업이 카드 폭 전체, 경고만 체크박스 | 설정 행(AOMSettingRow/AOMToggleRow): 팝업은 제 폭, 경고는 스위치, 임계값·지속 시간은 들여쓴 행. 경고 설명은 실제 범위(CPU 과열, 수동 제어 중 팬 정지) | iStat Menus 메뉴(#104, #110), Stats 보고서 §35(메뉴와 설정이 센서 수집기 하나 공유) |
| F | Folder Rules 예시(읽기 전용)의 "Select All (1)"이 살아 있는 파란 링크 | 예시에서는 꺼짐 | HIG 메뉴(#3) |
| G | 설정 ▸ General ▸ Launcher material: macOS 26 이상에서도 "Liquid Glass needs macOS 26" | macOS 26 이상은 "Frosted blur or Liquid Glass", 그 아래에서만 요구 사항 | HIG 새 디자인(#2) |
| J | 메뉴 막대 패널: "Save Copies" 스위치 아래 "Saving copies" | 저장된 개수("128 saved", 없으면 "Nothing saved yet") | Paste 타임라인(#21), Maccy(#24) |
| K | Activity 머리: "· 33 inputs" 옆 합계 "26 runs" | "33 inputs detected" — 감지된 입력과 실행된 횟수를 구분 | Apple 차트 설명(#106) |
| M | Workspace "4 of 10 modules ready" 오른쪽의 파란 ⋯ | 회색(Quick Links의 More와 같은 보조 메뉴) | HIG 툴바(#2: 컨트롤 종류 구분), DESIGN.md(강조색은 주 동작·선택만) |
| 린트 | 11 pt 캡션 글자 75줄(41개 파일)이 `textSecondary`(약 3.5:1) | `textGuide`(4.5:1). 아이콘·배경·호버 표시는 그대로 | DESIGN.md 7.42, Apple 접근성(#5, #6, #108) |
| 린트 | Menu Bar 항목 편집기의 그룹 ⌄ 메뉴에 이름 없음 | `help`와 VoiceOver 이름 | Apple Keyboards(#126) |
| 린트 | Two-Pane 폴더 이름·클립보드 패널 파일 이름이 끝에서 잘림 | 가운데에서 잘라 확장자가 남음 | HIG 목록(Exa 직접 검색: 파일 이름은 가운데 생략) |
| 단축키 | 녹화기 6곳의 규칙이 제각각: 튜토리얼·Text Actions는 ⇧A도 받음, Clipboard·런처는 ⌥E도 받음 | `KeyboardShortcut.typingRefusal` 하나: ⌘·⌃ 없이 ⇧·⌥만 있고 글자를 입력하거나 선택하는 키면 거절하고 이유를 말함. F키와 ⌥Space는 허용. 저장된 키는 그대로 작동. F키 목록 3벌 → 1벌 | KeyboardShortcuts(#121–#124, #127), MASShortcutValidator(#129), Apple(#126, #128), Shortcat Ghidra(§4) |
| Focus | 휴식 알림 HUD가 AOM의 HUD 규칙(전체 화면·발표 중 숨김)을 거치지 않음 | 마이크 사용 중, 발표 중, 전체 화면 앱이 앞에 있으면 기다렸다가 끝나면 1분 안에 표시. Focus 페이지 도움말에 적음 | LookAway Smart Pause(#96), Time Out(#93–#95, #101) |

## 3. 남긴 것

- **B** Audio 표의 "150% / Boost" 두 줄: 의도한 VStack(미터 칠 영역 밖)이고 행 높이 안에 들어간다.
- **H** Capture의 S/M/L/List를 View 메뉴로 옮기는 안: 기억하는 크기·단축키까지 바뀌는 일이라 이번 점검 범위 밖.
- **I** Window Tiling 제목이 툴바 제목과 겹침: 모든 도구 페이지가 페이지 머리에 기능 이름을 쓰는 공통 패턴(DESIGN.md 7.39)이다.
- **L** Files 즐겨찾기의 흐린 사각형: 샘플 모드에서 꺼진 "Open in Finder"다. 실제 사용에서는 켜지고, 꺼진 명령을 꺼진 채 보이는 것은 HIG(#3)와 같다.
- 런처 단축키 규칙은 저장된 키를 다시 검사하지 않는다(`set` 때만). 업데이트 뒤에도 기존 ⌥ 글자 키는 작동한다.

## 4. Ghidra 근거 (동작·API 이름만)

| 앱 (id) | 본 것 | 쓴 곳 |
|---|---|---|
| Shortcat (38) | 0002200 행 42: keyDown 처리에서 `NSEvent.type`·`modifierFlags`·`specialKey`를 읽고, fn·숫자 패드·Caps Lock 비트는 빼고 "수식키 없는 Tab"인지 판단. 0002300 행 2: `keyCode`와 `modifierFlags`를 정규화한 뒤 비교 | fn은 수식키로 세지 않는 AOM 녹화기 규칙 유지, 비교 전 정규화(KeyboardShortcut.normalized) 유지 |
| Stats (35) | 0000000 행 1: 모듈 목록에서 Sensors를 Disk·Network·Battery와 나란히 독립 객체로 생성. 보고서 §35: 메뉴와 설정창이 같은 센서를 볼 때 수집기 하나 공유 | 센서 설정 화면 3곳(System Tools, Menu Bar, 안내 설정)이 같은 행 구성과 SensorHistory 하나를 씀 |
| PastePal (29) | 0000300 행 51, 0000400 행 9: 항목 행이 `ByteCountFormatter.stringFromByteCount` 결과를 SwiftUI `Text`로 표시. 보고서 §29: 창마다 진입점은 달라도 저장소는 하나 | 메뉴 막대 패널이 같은 ClipboardStore의 개수를 보여 줌 |
| AlDente (37) | 보고서 §37: 요청한 값과 기기에 반영된 값을 나눠 미지원·대기 상태를 드러냄. (`SMAppService`·`SMJobBless` 리터럴은 324개 중 앞 24개 샤드에서 찾지 못함) | 도우미 없는 빌드에서 못 쓰는 버튼을 내놓지 않음 |
| eqMac (18) | 보고서 §18: EQ 설정을 장치 전환과 따로 저장 | 저장된 효과를 인스펙터 행으로 따로 보여 줌 |

## 5. 레퍼런스 139개

Exa 에이전트(15개 범주, 47회 검색)가 고른 1차 자료다. 줄 끝은 AOM에 옮길 수 있는 동작 요약.

### Apple HIG·WWDC (macOS) (10)

1. [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars.md) · developer.apple.com — Let users customize sidebar contents, group deeper hierarchy with disclosure controls, and provide familiar controls to show or hide the sidebar.
2. [Build an AppKit app with the new design](https://developer.apple.com/videos/play/wwdc2025/310/) · developer.apple.com — Group related toolbar controls, separate control types, and remove glass styling from noninteractive titles and status indicators.
3. [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar.md) · developer.apple.com — Keep standard menus in their expected order, show unavailable commands disabled rather than hidden, and support familiar keyboard shortcuts.
4. [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers.md) · developer.apple.com — Use popovers for a few related tasks, point them toward their source, show one at a time, and save changes before automatic dismissal.
5. [Change Display settings for accessibility on Mac - Apple Support](https://support.apple.com/guide/mac-help/change-display-settings-for-accessibility-unac089/mac) · support.apple.com — Support Reduce Transparency and Increase Contrast; use solid backgrounds and stronger borders to improve readability without relying on color alone.
6. [Make your Mac app more accessible to everyone](https://developer.apple.com/videos/play/wwdc2025/229/) · developer.apple.com — Group related accessibility elements into containers, while avoiding excessive nesting, so VoiceOver can navigate dense Mac interfaces efficiently.
7. [Menus](https://developer.apple.com/design/human-interface-guidelines/menus.md) · developer.apple.com — Use familiar labels and organization for menu items across both system-provided and custom menus.
8. [macOS Settings Window Guidelines](https://zenn.dev/usagimaru/articles/b2a328775124ef?locale=en) · zenn.dev — Apply settings immediately in a modeless window; avoid Save and Cancel buttons when changes can update the app directly.
9. [Apple Human Interface Guidelines — Lists and tables — v28 vs v27](https://appguidelines.com/human-interface-guidelines/version/28/lists-and-tables/) · appguidelines.com — Give list and table rows explicit selection, removal, and reordering controls when users need to manage the contents.
10. [Customize toolbars on Mac - Apple Support](https://support.apple.com/guide/mac-help/customize-toolbars-mchlb294260e/mac) · support.apple.com — Let users choose which toolbar buttons appear and whether to show icons, text, or both.

### 명령 팔레트·런처 (10)

11. [Action Panel · Raycast Manual](https://manual.raycast.com/action-panel) · manual.raycast.com — Open a contextual Action Panel with ⌘K, organize actions into sections, display shortcuts beside them, and support fuzzy action search.
12. [Keyboard Shortcuts · Raycast Manual](https://manual.raycast.com/keyboard-shortcuts) · manual.raycast.com — Support ⌘K to toggle the Action Panel, Enter to execute the selected action, Escape to close or go back, and typing to filter actions.
13. [Search Bar](https://manual.raycast.com/search-bar.md) · manual.raycast.com — Use a central search entry point with real-time results; Enter runs the primary action, ⌘Enter runs a secondary action, and ⌘K opens item actions.
14. [Command Aliases & Hotkeys · Raycast Manual](https://manual.raycast.com/command-aliases-and-hotkeys) · manual.raycast.com — Expose command configuration from the Action Panel, allowing users to assign aliases and record global hotkeys directly from search results.
15. [Universal Actions - Features - Alfred Help and Support](https://www.alfredapp.com/help/features/universal-actions/) · alfredapp.com — Filter contextual actions by selected item type, and provide separately configurable shortcuts for actions invoked inside the app or from other macOS applications.
16. [Alfred Cheatsheet - Getting Started with Alfred - Alfred Help and Support](https://www.alfredapp.com/help/getting-started/cheatsheet/) · alfredapp.com — Use the right arrow to reveal actions for results, and support a configurable shortcut for actions on selected content from other macOS applications.
17. [Introduction](https://obdev.at/resources/launchbar/help/Introduction.html) · obdev.at — Use Return to open items, Tab to send them to a target, right arrow to navigate sub-items, and Space to enter required text.
18. [Actions](https://help.obdev.at/resources/launchbar/help/Actions.html) · help.obdev.at — Provide an item-specific action menu alongside direct shortcuts for opening, previewing, revealing, navigating, and sending selected items.
19. [Instant Send](https://help.obdev.at/resources/launchbar/help/InstantSend.html) · help.obdev.at — Let users send selected text or files into the launcher with a held shortcut, then type an abbreviation to choose the destination.
20. [Spotlight keyboard shortcuts on Mac - Apple Support](https://support.apple.com/guide/mac-help/spotlight-keyboard-shortcuts-mh26783/mac) · support.apple.com — Provide dedicated shortcuts to filter search by Applications, Files, Actions, and Clipboard, using ⌘1, ⌘2, ⌘3, and ⌘4 respectively.

### 클립보드 관리자 (8)

21. [Paste on Mac: clipboard history & pinboards — Paste Help](https://pasteapp.io/help/paste-on-mac) · pasteapp.io — Show clipboard items in a visual timeline with previews, source apps, and copy times; provide keyboard navigation, instant search, filters, and persistent pinboards.
22. [Search and filters — Paste Help](https://pasteapp.io/help/search-and-filters) · pasteapp.io — Expose type, app, pinboard, date, and device filters in the search field; keep active filters visible, combinable, and applied to live results.
23. [Organize with Pinboards — Paste Help](https://pasteapp.io/help/organize-with-pinboards) · pasteapp.io — Let users create named, color-coded collections, reorder them and their items by drag and drop, and pin multiple selected search results.
24. [p0deje/Maccy](https://github.com/p0deje/Maccy) · github.com — Provide keyboard-first clipboard search with shortcuts for selecting, pinning, deleting, and pasting either formatted or unformatted content.
25. [Releases · p0deje/Maccy · GitHub](https://github.com/p0deje/Maccy/releases) · github.com — Support drag-and-drop reordering and inline editing of pinned items, and ensure pinned-item navigation works with VoiceOver.
26. [Settings (PastePal) · IndieGoodies Docs](https://docs.indiegoodies.com/pastepal/Mac/settings) · docs.indiegoodies.com — Provide controls for retention, app allowlists, ignored apps and content types, pattern exclusions, collections, and optional image synchronization.
27. [5. Keep important clips (PastePal) · IndieGoodies Docs](https://docs.indiegoodies.com/pastepal/tutorials/keep-clips) · docs.indiegoodies.com — Let users place clips in collections, lock or name them for searchable protection, and exclude sensitive apps, content types, or text patterns.
28. [Clipboard History · Raycast Manual](https://manual.raycast.com/clipboard-history) · manual.raycast.com — Support searchable, type-filtered clipboard entries with previews, renaming, pinning, keyboard actions, format-aware paste, and plain-text conversion.

### 화면 캡처·녹화 (9)

29. [CleanShot X – All Features](https://cleanshot.com/features) · cleanshot.com — Show a post-capture overlay with copy, save, annotate, sharing, file information, drag-and-drop, position, size, and auto-close controls.
30. [CleanShot X – Screen Recording](https://cleanshot.com/screen-recording) · cleanshot.com — Provide recording controls for camera, microphone, system audio, click highlights, keystrokes, cursor effects, and MP4 or GIF export.
31. [ScrollingCapture](https://shottr.cc/kb/scrollingcapture) · shottr.cc — Offer automatic or manual scrolling capture with area selection, Escape cancellation, configurable speed and maximum height, and an editor for cropping results.
32. [Shortcuts](https://shottr.cc/kb/shortcuts) · shottr.cc — Expose commands in the app menu so users can assign local macOS shortcuts using exact menu titles and modifier keys.
33. [Shottr – Screenshot Annotation App For Mac](https://shottr.cc/) · shottr.cc — Provide annotation tools for text, drawings, highlights, spotlights, pixelation, object removal, cropping, and keyboard-based selection adjustments.
34. [Xnapper – The Beautiful Screenshot App for Mac](https://xnapper.com/) · xnapper.com — Provide automatic screenshot balancing, configurable backgrounds, sensitive-data redaction, text selection, history, global shortcuts, and window capture.
35. [How to Quickly Annotate and Send a Screenshot with Xnapper](https://xnapper.com/blog/annotate-screenshot) · xnapper.com — Open captures in an annotation window with text, arrows, shapes, adjustable appearance controls, regional redaction, blur, and text selection.
36. [Kap - Capture your screen](https://getkap.co/) · getkap.co — Provide screen recording with optional audio, click highlighting, trimming, and export to GIF, MP4, WebM, or APNG.
37. [wulkano/Kap](https://github.com/wulkano/Kap/) · github.com — Start recording from a menu bar icon, support region selection, and provide Option-click pause plus right-click access to additional options.

### 오디오 라우팅·믹서 (9)

38. [Rogue Amoeba · SoundSource Manual — Applications](https://www.rogueamoeba.com/support/manuals/soundsource/?page=application-adjustments) · rogueamoeba.com — List favorite, active, and recently active apps with per-app meters, volume, mute, output routing, effects, timed mute, and expandable options.
39. [Rogue Amoeba · SoundSource Manual — Menu Bar Controls](https://rogueamoeba.com/support/manuals/soundsource/?page=menu-bar-controls) · rogueamoeba.com — Provide menu-bar access to the main window, optional per-source meters, and one-click muting for active applications and audio devices.
40. [Rogue Amoeba · SoundSource Manual — Output Groups](https://rogueamoeba.com/support/manuals/soundsource/?page=output-groups) · rogueamoeba.com — Let users create named output groups, select multiple devices, adjust each device independently, and route application or system audio to a group.
41. [Rogue Amoeba · Audio Hijack Manual — Mastering Sessions](https://www.rogueamoeba.com/support/manuals/audiohijack/?page=masteringsessions) · rogueamoeba.com — Use a left-to-right audio grid where users connect source, effect, meter, recording, and output blocks into configurable processing sessions.
42. [Rogue Amoeba · Audio Hijack Manual — Sidebar Controls](https://www.rogueamoeba.com/support/manuals/audiohijack/?page=sidebarcontrols) · rogueamoeba.com — Place a draggable block library beside the session grid, enable automatic connections by default, and offer manual routing as an option.
43. [Rogue Amoeba · Audio Hijack Manual — Starting Simple](https://rogueamoeba.com/support/manuals/audiohijack/?page=startingsimple) · rogueamoeba.com — Represent each audio session as a visible pipeline of application, recorder, and output-device blocks.
44. [kyleneideck/BackgroundMusic](https://github.com/kyleneideck/BackgroundMusic/) · github.com — Provide per-application volume sliders and an auto-pause control that pauses supported music players when another audio source starts.
45. [Background Music v0.5.0](https://github.com/kyleneideck/BackgroundMusic/releases/tag/v0.5.0) · github.com — Include per-app mute controls and configurable auto-pause delays; document browser and Discord volume-support coverage in the interface or help.
46. [eqMac - System Audio processing for macOS](https://eqmac.app/help/general/what-is-eqmac-and-why-do-i-need-it) · eqmac.app — Provide system audio processing with volume boosting, HDMI volume control, left-right balance adjustment, and—where available—per-application volume mixing.

### 창 관리 (9)

47. [rxhanson/Rectangle](http://github.com/rxhanson/Rectangle) · github.com — Provide edge and corner snap zones for halves, quarters, thirds, and maximization, with an optional blurred footprint preview before release.
48. [Rectangle](https://rectangleapp.com/) · rectangleapp.com — Support keyboard shortcuts and draggable edge or corner snap areas, including portrait-display layouts.
49. [Magnet – Window manager for Mac](https://magnet.crowdcafe.com/) · magnet.crowdcafe.com — Offer keyboard shortcuts, menu-bar access, and drag zones for fullscreen, halves, quarters, thirds, and vertical-display layouts.
50. [Custom Actions](https://manytricks.com/moom/help/customactions.html) · manytricks.com — Let users save visible multi-application window layouts and restore them for the associated applications or most-recently-used windows.
51. [Palette](https://manytricks.com/moom/help/palette.html) · manytricks.com — Provide a configurable hover palette with custom actions and an optional grid for dragging out window size and position.
52. [Overview of Moom](https://manytricks.com/moom/help/index.html) · manytricks.com — Provide a window-control palette and let users save layouts for recall across associated applications or most-recently-used windows.
53. [mrkai77/Loop](https://github.com/MrKai77/Loop/) · github.com — Use an optional trigger-key radial menu with directional resize previews, assignable shortcuts, repeatable cycles, and edge-stashed windows.
54. [Releases · mrkai77/Loop · GitHub](https://github.com/mrkai77/Loop/releases) · github.com — Support configurable trigger timing, edge-aware radial-menu interaction, keyboard-linked actions, and customizable animated previews.
55. [Mizage - Divvy](https://mizage.com/divvy/) · mizage.com — Show a screen grid and let users drag across cells to resize and position the active window in one gesture.

### 메뉴 막대 관리 (8)

56. [Bartender 7 — Own your menu bar](https://www.macbartender.com/) · macbartender.com — Offer configurable menu-bar spacing, including tighter presets, so users can fit more items without rearranging them.
57. [Bartender 6 - Take control of your Menu bar](https://www.macbartender.com/Bartender6/) · macbartender.com — Provide groups, presets, triggers, styling, and keyboard search to organize, reveal, and activate menu-bar items contextually.
58. [Bartender 5 - Menu bar item groups](https://macbartender.com/b5blog/Bartender5-menu-bar-groups/) · macbartender.com — Let users create menu-bar groups by dragging an Add menu bar item group control into the desired position.
59. [GitHub - jordanbaird/Ice: Powerful menu bar manager for macOS · GitHub](https://github.com/jordanbaird/Ice) · github.com — Use visible, hidden, and always-hidden sections, with hover, click, scrolling, search, and drag-and-drop controls for managing menu-bar items.
60. [Ice/Settings/SettingsPanes/HotkeysSettingsPane.swift](https://github.com/jordanbaird/Ice/blob/main/Ice/Settings/SettingsPanes/HotkeysSettingsPane.swift) · github.com — Organize hotkey settings into section toggles, menu-bar search, Ice Bar controls, section dividers, and application-menu toggles.
61. [Ice/Settings/SettingsPanes/GeneralSettingsPane.swift](https://github.com/jordanbaird/Ice/blob/main/Ice/Settings/SettingsPanes/GeneralSettingsPane.swift) · github.com — Allow users to hide the Ice icon while preserving settings access through right-clicking an empty menu-bar area.
62. [docs/MANUAL.md](https://github.com/dwarvesf/hidden/blob/develop/docs/MANUAL.md) · github.com — Use an arrow or separator as the boundary, with Command-drag placement determining which icons remain hidden when collapsed.
63. [consolelabs/hidden](https://github.com/consolelabs/hidden/) · github.com — Support arrow toggling, Option-click access to always-hidden icons, Command-drag organization, configurable delay, shortcuts, and hover or scroll reveals.

### 자동화·폴더 규칙 (10)

64. [Preview a Rule – Noodlesoft](https://www.noodlesoft.com/manual/hazel/work-with-folders-rules/create-edit-rules/preview-a-rule/) · noodlesoft.com — Provide a live preview for one selected item, showing overall match status and per-condition indicators without executing actions.
65. [Understand the Logic of Rules – Noodlesoft](https://www.noodlesoft.com/manual/hazel/work-with-folders-rules/create-edit-rules/understand-the-logic-of-rules/) · noodlesoft.com — Evaluate rules in order, run only the first match by default, and provide an explicit action to continue matching later rules.
66. [manual:Editor Window [Keyboard Maestro Wiki]](https://wiki.keyboardmaestro.com/manual/Editor_Window) · wiki.keyboardmaestro.com — Show a macro’s name, enabled state, triggers, and actions together; separately test selected actions or run the entire macro.
67. [manual:Macro Debugger [Keyboard Maestro Wiki]](https://wiki.keyboardmaestro.com/manual/Macro_Debugger) · wiki.keyboardmaestro.com — Provide debugger controls to pause, continue, step over, step into, step out, edit the current action, and cancel a running macro.
68. [manual:Macros [Keyboard Maestro Wiki]](https://wiki.keyboardmaestro.com/manual/Macros) · wiki.keyboardmaestro.com — Model macros as triggers plus ordered actions, allowing users to add, remove, reorder, enable, and disable them in the editor.
69. [Testing your actions in Shortcuts on Mac - Apple Support](https://support.apple.com/guide/shortcuts-mac/test-your-actions-apda75604f37/mac) · support.apple.com — Support inserting a Quick Look step between actions so users can inspect intermediate content while testing a shortcut.
70. [Create a custom shortcut on Mac - Apple Support](https://support.apple.com/guide/shortcuts-mac/create-a-custom-shortcut-apd84c576f8c/mac) · support.apple.com — Provide distinct Test and Stop controls in the shortcut editor for starting and ending shortcut execution.
71. [Navigate the action list in Shortcuts on Mac - Apple Support](https://support.apple.com/guide/shortcuts-mac/navigate-the-action-list-apdc33e4f4da/mac) · support.apple.com — Let users browse actions by category or app, search them, and inspect each action’s accepted input and resulting output before insertion.
72. [Trigger Conditions & Conditional Activation Groups · BetterTouchTool Documentation](https://docs.folivora.ai/docs/actions/conditions/) · docs.folivora.ai — Separate continuously evaluated activation groups from trigger-level conditions, and clearly indicate whether false conditions preserve or suppress default behavior.
73. [Global and App Specific Triggers · BetterTouchTool Documentation](https://docs.folivora.ai/docs/configuration/global-vs-app-specific/) · docs.folivora.ai — Provide global, app-specific, and conditional activation scopes, with clear precedence and conflict behavior when triggers overlap.

### 파일 선반·드롭 영역 (10)

74. [Yoink for Mac - Simplify and Improve Drag and Drop](https://eternalstorms.at/yoink/mac/) · eternalstorms.at — Show a temporary shelf when dragging starts or near an edge, with an option to position it at the pointer.
75. [April 2019 – Eternal Storms Software · Blog](https://blog.eternalstorms.at/2019/04/) · blog.eternalstorms.at — Group multi-file drags into a Stack and provide a way to split it when users need an individual file.
76. [Yoink for Mac - Usage Tips](https://eternalstorms.at/yoink/mac/tips/) · eternalstorms.at — Provide per-item lock controls so files remain on the shelf after dragging, plus a shortcut to lock or unlock all.
77. [Dropover — Instant Actions](https://dropoverapp.com/kb/instant-actions) · dropoverapp.com — Reveal share and processing actions while dragging; let users cancel by moving away before dropping.
78. [Dropover: Pro tips for Dropover](https://dropoverapp.com/tips) · dropoverapp.com — Support Command-click multi-selection, visibly highlight selected files, and allow dragging or applying actions only to that selection.
79. [Dropover — Keyboard shortcuts](https://dropoverapp.com/kb/shelf-keyboard-shortcuts) · dropoverapp.com — Offer configurable shortcuts for Quick Look, clearing, actions, docking, copying, and pasting, with separate global and active-shelf scopes.
80. [Aptonic - Dropzone 5](https://aptonic.com/) · aptonic.com — Use configurable action grids with adjustable columns and multiple workflow-specific grids, alongside a separate temporary Drop Bar.
81. [Introducing Floating Drop Bar in Dropzone 4](https://aptonic.com/blog/introducing-floating-drop-bar-in-dropzone-4) · aptonic.com — Let users stack, reorder, preview, rename, and lock staged files, with an optional floating window that stays visible above other windows.
82. [Aptonic - Dropzone 5 Release Notes](https://aptonic.com/releasenotes) · aptonic.com — Let users switch grids by dragging over the grid switcher and independently show or hide Add to Grid and Drop Bar areas.
83. [Dropover for Mac: Drag and drop. At your own pace](https://dropoverapp.com/) · dropoverapp.com — Let users create named, colored shelves, dock them to screen edges, pin frequently used shelves, and repeat recent actions.

### 텍스트 선택 동작 (9)

84. [Basics — PopClip](https://www.popclip.app/guide/basics) · popclip.app — Support pointer selection, long press, and a configurable keyboard shortcut as distinct ways to open the popup.
85. [Settings — PopClip](https://www.popclip.app/guide/settings) · popclip.app — Group appearance triggers, app and website exclusions, shortcut recording, size, color, and position controls in Settings.
86. [Extensions — PopClip](https://www.popclip.app/guide/extensions) · popclip.app — Treat extensions as installable packages and actions as configurable bar buttons; allow one extension to provide multiple independently configured action instances.
87. [Built-in Actions — PopClip](https://www.popclip.app/guide/actions) · popclip.app — Show only context-relevant actions, while allowing users to rearrange, rename, restyle, delete, and restore built-in actions.
88. [Action properties — PopClip Developer](https://www.popclip.app/dev/actions) · popclip.app — Use requirements and regular expressions to control action visibility, and let actions optionally keep the popup open after activation.
89. [Requirement · PopClip JavaScript API Reference](https://www.popclip.app/dev/api/types/Requirement.html) · popclip.app — Support option-dependent action visibility using requirement strings that compare configured option identifiers and values.
90. [PopClip Version History](https://www.popclip.app/changelog) · popclip.app — Provide searchable, reorderable action collections with folders, duplication, keyboard commands, undo/redo, and per-action extension menus.
91. [Developer Changelog — PopClip Developer](https://www.popclip.app/dev/changelog) · popclip.app — Dismiss stay-visible actions in keyboard mode, and let key-sending actions target the session, application, or HID event stream.
92. [Guide to using the Keyboard Shortcut trigger in PopClip - How-Tos & Guides - PopClip Forum](https://forum.popclip.app/t/guide-to-using-the-keyboard-shortcut-trigger-in-popclip/201) · forum.popclip.app — In keyboard-triggered mode, support arrow-key navigation, Return or Space activation, and Escape dismissal for popup actions.

### 집중·휴식 알림 (9)

93. [Dejal - Time Out - User Guide](https://dejal.com/timeout/guide/prefs-break-appearance.html) · dejal.com — Provide separate Postpone and Skip controls, with configurable postponement intervals and options to hide either control.
94. [Break Controls page](https://dejal.com/help/timeout/en/controls.html) · dejal.com — Group postpone and skip controls, expose postponement duration settings, and optionally delay or limit access to these actions.
95. [Keep skipping your breaks? Try these settings - Dejal](https://dejal.com/blog/keep-skipping-your-breaks-try-these-settings/) · dejal.com — Add a brief configurable delay before Postpone and Skip become active, with per-break, hourly, or daily limits.
96. [Smart Pause](https://lookaway.com/docs/high-engagement/) · lookaway.com — Postpone reminders during detected meetings, video playback, fullscreen games, screen sharing, or selected focus apps; offer a configurable post-activity delay.
97. [Setting Up LookAway](https://lookaway.com/docs/setting-up/) · lookaway.com — Offer selectable skip policies: unrestricted skipping, a short disabled period before Skip activates, or no skipping.
98. [LookAway 1.12 - Smarter and Less Interruptive](https://lookaway.com/blog/2025/04/30/lookaway-112-smarter-and-less-interruptive/) · lookaway.com — Offer one- and five-minute Snooze choices on the break screen, distinct from Skip and excluded from skip counts.
99. [hovancik/stretchly](https://github.com/hovancik/stretchly) · github.com — Allow one postponement per break, then enable Skip only after a configured interval; expose both actions in the break window.
100. [Stretchly - The break time reminder app](https://hovancik.net/stretchly/about/) · hovancik.net — Place Postpone and Skip actions in the reminder window, and support separate strict-mode preferences for limiting break controls.
101. [Dejal - Time Out - User Guide](https://dejal.com/timeout/guide/prefs-break-timer.html) · dejal.com — Reset the break schedule after configurable inactivity so returning users do not receive an immediately due reminder.

### 시스템 모니터링·차트 (9)

102. [Stats - Free macOS Menu Bar System Monitor](https://mac-stats.com/) · mac-stats.com — Let users choose chart, number, gauge, or dot presentations, then combine, reorder, and color monitoring widgets.
103. [History graphs](https://weather.bjango.com/help/istatmenus7/historygraphs/) · weather.bjango.com — Scale history graphs so peaks remain visible, and show gaps where measurements were not recorded during sleep.
104. [Welcome to iStat Menus](https://bjango.com/help/istatmenus7/welcome/) · bjango.com — Let users enable, disable, reorder, add, remove, and configure individual menu-bar metrics.
105. [Rules](https://bjango.com/help/istatmenus7/rules/) · bjango.com — Use temporary notifications for timely information and persistent notifications for events users should not miss.
106. [Design an effective chart](https://developer.apple.com/videos/play/wwdc2022/110340/) · developer.apple.com — Add concise chart descriptions, VoiceOver navigation for data values, and audio-graph access for visual data.
107. [Swift Charts: Raise the bar](https://developer.apple.com/videos/play/wwdc2022/10137/) · developer.apple.com — Make charts fit available layouts, support Dynamic Type and screen sizes, and provide meaningful accessibility labels and values.
108. [Bring accessibility to charts in your app](https://developer.apple.com/videos/play/wwdc2021/10122/) · developer.apple.com — Group charts for VoiceOver, label them, expose each data point, use non-color distinctions, and support Increase Contrast and Reduce Transparency where applicable.
109. [Global settings](https://bjango.com/help/istatmenus6/global/) · bjango.com — Offer separate light and dark styling, adjustable graph borders, configurable colors, and update-frequency controls.
110. [Menus](https://bjango.com/help/istatmenus7/menus/) · bjango.com — Let users hide and reorder dropdown metrics so dashboards emphasize the information they consider important.

### 빈 상태·오류·권한·피드백 (10)

111. [Designing Empty States in Complex Applications: 3 Guidelines - NN/G](https://www.nngroup.com/articles/empty-state-interface-design/) · nngroup.com — Use empty-state text to distinguish loading, filtering, errors, and genuinely absent content, then provide a direct next step when appropriate.
112. [Error-Message Guidelines - NN/G](https://www.nngroup.com/articles/error-message-guidelines/) · nngroup.com — Place plain-language error text beside the affected control and explain the specific problem and corrective action without relying on color alone.
113. [User Control and Freedom (Usability Heuristic #3) - NN/G](https://www.nngroup.com/articles/user-control-and-freedom/) · nngroup.com — Make undo discoverable near reversible actions, using visible controls such as toolbar buttons, menus, or contextual snackbars.
114. [Confirmation Dialogs Can Prevent User Errors - NN/G](https://www.nngroup.com/articles/confirmation-dialog/) · nngroup.com — Use confirmations only for serious or irreversible actions; describe consequences specifically and label buttons with their outcomes.
115. [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts.md) · developer.apple.com — Use alerts sparingly for actionable, uncommon, irreversible problems; provide a clearly labeled Cancel option and avoid alerts for routine undoable actions.
116. [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy.md) · developer.apple.com — Request only necessary permissions when users invoke the related feature, and explain clearly how the app uses the requested data or capability.
117. [Snackbar - Material Design 3](https://m3.material.io/components/snackbar/guidelines) · m3.material.io — Use one temporary snackbar for low-priority feedback with at most one action; also provide inline feedback because auto-dismissal can be inaccessible.
118. [Empty states · Carbon Design System](https://www.carbondesignsystem.com/building-blocks/core/patterns/empty-states) · carbondesignsystem.com — Give empty states a concise title, explain why the area is empty, and provide a primary action that helps populate it.
119. [Control access to screen and system audio recording on Mac - Apple Support](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac) · support.apple.com — Direct users to Privacy & Security > Screen & System Audio Recording, where they can enable or disable recording separately for each app.
120. [macOS permissions · User Guide · Shotomatic](https://www.shotomatic.com/guide/get-started/macos-permissions) · shotomatic.com — Show each required permission’s status, link to its System Settings panel, and provide refresh status after users grant access.

### 단축키 녹화·충돌 (9)

121. [sindresorhus/KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts/) · github.com — Provide a settings recorder for customizable shortcuts, persist them, and warn users when a choice conflicts with system or app menu shortcuts.
122. [KeyboardShortcuts - KeyboardShortcuts.Recorder](https://sindresorhus.com/playground/KeyboardShortcuts_Recorder/) · sindresorhus.com — Place shortcut recording in preferences and show a user-friendly alert when the selected combination is already used.
123. [Sources/KeyboardShortcuts/Shortcut.swift](https://github.com/sindresorhus/KeyboardShortcuts/blob/main/Sources/KeyboardShortcuts/Shortcut.swift) · github.com — Normalize recorded modifier flags before storing and comparing shortcuts so equivalent combinations are treated consistently.
124. [Sources/KeyboardShortcuts/KeyboardShortcuts.swift](https://github.com/sindresorhus/KeyboardShortcuts/blob/main/Sources/KeyboardShortcuts/KeyboardShortcuts.swift) · github.com — Temporarily pause active hotkeys while recording so users can re-record a shortcut that is currently assigned.
125. [Kentzo/ShortcutRecorder](https://github.com/kentzo/shortcutrecorder) · github.com — Keep shortcut capture, validation, and local or global monitoring as separate components so each concern can be tested and configured independently.
126. [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards.md) · developer.apple.com — Support Full Keyboard Access, preserve standard shortcuts, and add custom shortcuts only for frequent app-specific commands.
127. [Sources/KeyboardShortcuts/RecorderCocoa.swift](https://github.com/sindresorhus/KeyboardShortcuts/blob/main/Sources/KeyboardShortcuts/RecorderCocoa.swift) · github.com — Let users clear with Delete, cancel with Escape, reject unsupported bare keys, and validate application conflicts before saving.
128. [Change a conflicting keyboard shortcut on Mac - Apple Support](https://support.apple.com/guide/mac-help/change-a-conflicting-keyboard-shortcut-on-mac-mchlp2864/mac) · support.apple.com — Show a warning for conflicting shortcuts and let users replace one directly by pressing a new key combination.
129. [Framework/Model/MASShortcutValidator.h](https://github.com/cocoabits/MASShortcut/blob/master/Framework/Model/MASShortcutValidator.h) · github.com — Reject overly simple or system-used shortcuts by default, and treat Option-only combinations cautiously because they may produce special characters.

### macOS SwiftUI 구현 (10)

130. [Inspectors in SwiftUI: Discover the details](https://developer.apple.com/videos/play/wwdc2023/10161/) · developer.apple.com — Present selected-item details in a trailing inspector; make its column resizable with minimum, ideal, and maximum widths, preserving user-resized width.
131. [The SwiftUI cookbook for focus](https://developer.apple.com/videos/play/wwdc2023/10162/) · developer.apple.com — Ensure keyboard-targeted controls visibly indicate focus so users can anticipate where keyboard, remote, or Digital Crown input will go.
132. [SwiftUI on the Mac: Build the fundamentals](https://developer.apple.com/videos/play/wwdc2021/10062/) · developer.apple.com — Use a table for multi-column data requiring selection, sorting, filtering, or editing; use a list for simpler visual collections.
133. [What's new in SwiftUI](https://developer.apple.com/videos/play/wwdc2022/10052/) · developer.apple.com — Provide selection-based context menus with different actions for empty areas, one selected row, and multiple selected rows.
134. [contextMenu(forSelectionType:menu:primaryAction:) — Apple Developer Docs](https://apple-docs.everest.mt/docs/swiftui/view/contextmenu(forselectiontype:menu:primaryaction:)/) · apple-docs.everest.mt — Match the context menu’s selection type to the container’s selection type, and vary menu contents for empty, single-item, and multi-item contexts.
135. [Inspectors in SwiftUI](https://www.nilcoalescing.com/blog/InspectorInSwiftUI/) · nilcoalescing.com — Apply the inspector near the top of the view hierarchy and configure macOS column resizing with minimum, ideal, and maximum widths.
136. [Settings Form Layout (Part 1) - Swift Talk - objc.io](https://talk.objc.io/episodes/S01E474-settings-form-layout-part-1) · talk.objc.io — Align settings section labels consistently in a right-aligned column and controls in a left-aligned column using a shared alignment guide.
137. [focusEffectDisabled(_:) · Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/view/focuseffectdisabled(_:)) · developer.apple.com — Disable focus effects only when necessary, and check ancestor modifiers because a higher-level focusEffectDisabled setting overrides descendants.
138. [onHover(perform:) · Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/view/onhover(perform:)) · developer.apple.com — Use onHover to detect pointer entry and exit, then update UI state only for deliberate hover-specific behavior.
139. [Use KeyPath to drive programmatic focus](https://www.nilcoalescing.com/blog/KeyPathFocus/) · nilcoalescing.com — Use FocusState with focused to move validation focus directly to the first form field requiring correction.

## 6. CI

마지막 코드 커밋 `8a23fc25` 기준.

| 실행 | 결과 |
|---|---|
| 테스트 [49691455926](https://github.com/kyw1-2/All-of-MacOS/actions/runs/49691455926) | 성공. 1,699개 실행, 17개 건너뜀, 실패 0. 바꾼 파일에서 새 경고 없음(ClipboardSettingsView:29, TutorialView:229 경고는 이전부터 있던 줄) |
| UI 스냅샷 [49691460448](https://github.com/kyw1-2/All-of-MacOS/actions/runs/49691460448) | 라이트·다크 모두 성공, 이미지 94장 |

스냅샷으로 직접 본 화면:

- System Tools: Battery & Power 카드에 제목이 한 번만 나오고, 헬퍼가 없는 빌드라 헬퍼 버튼이 없음. Sensors 행이 다른 설정 카드와 같은 줄에 맞음
- Audio 인스펙터: Effects가 Overdrive, Balance, Magic Boost, Equalizer 네 행으로 나옴
- 메뉴 막대 패널: Save Copies 아래에 "Nothing saved yet"
- Workspace: 상태 ⋯ 메뉴가 회색
- Activity: "33 inputs detected"
- Folder Rules 예시: Select All이 흐리게(비활성) 나옴

CI가 확인하지 못하는 것:

- 헬퍼가 들어 있는 빌드에서 Enable/Refresh 버튼이 다시 나오는지
- 실제 통화(마이크 사용), 발표, 전체 화면 앱에서 휴식 알림이 미뤄지는지
- 각 단축키 녹화기에서 ⇧·⌥만 쓴 조합을 직접 눌렀을 때 거절 문구나 경고음이 나오는지
- 실행기 재질 설명은 macOS 26 이상에서만 "Frosted blur or Liquid Glass"로 바뀌는데, 스냅샷의 해당 행은 화면 밖이라 보지 못함
