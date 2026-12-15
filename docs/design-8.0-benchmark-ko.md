# Workbench 8.0: 앱 UX 벤치마크

공식 제품 문서·지원 가이드·개발자 자료를 기준으로 서로 다른 앱 **93개**를 비교했다. 수상작과 각 작업 영역에서 쓰이는 전문 도구를 섞었다. 각 앱이 상을 받았다거나 모두를 실기 실행했다는 뜻은 아니다. 오른쪽 열은 AOM에 대한 판단이며, 모든 제안을 이 릴리스에 넣었다는 의미는 아니다.

## 무엇을 남기고 무엇을 버렸나

- **시작은 작업에서.** Things·Linear에서 빠른 이동과 필요할 때만 나오는 즐겨찾기를 참고했다. 큰 소개 카드보다 바로 시작하고 이전 작업으로 돌아오는 경로를 앞세운다.
- **선택한 대상과 실제 실행을 연결.** Raycast·Quicksilver·Paste를 참고해 현재 Enter/빠른 동작이 무엇인지 보인다. AOM의 AI Tab은 미전송 초안이고, 취소·한글 조합·파일 승인 경계는 유지한다.
- **도구의 모양은 다르게, 조작의 문법은 같게.** Capture는 이미지 중심, Clipboard는 목록과 본문, Audio는 출력과 믹서, Menu Bar는 위치와 제어가 중심이다. 공통은 현재 범위와 상태, 한 가지 기본 동작, 필요할 때 열리는 상세다.
- **유지 비용을 먼저 본다.** 앱마다 보이는 외형을 복제하거나 외부 라이브러리를 얹지 않는다. 보이는 화면만 갱신하고, 숨긴 뷰나 닫힌 인스펙터에 새 작업을 예약하지 않는다.

관련 시스템 기준: [Apple macOS HIG](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/), [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [SwiftUI 성능·뷰 ID](https://developer.apple.com/videos/play/wwdc2023/10160/).

## 탐색·작업공간 (15)

| 앱 · 공식 근거 | 공식 문서에서 확인한 동작 | AOM에 적용할 판단 |
| --- | --- | --- |
| [Things 3](<https://culturedcode.com/things/support/articles/2803584/>) | Quick Find는 검색과 화면 이동을 합치고 첫 단계에서는 항목명과 태그에 집중한다. | Workspace에서 ⌘K로 바로 진입하고 명령 찾기와 실행을 한 경로로 연결한다. |
| [Linear](<https://linear.app/docs/favorites>) | 첫 항목을 고정해야 상단에 즐겨찾기 구역이 생긴다. | 고정 항목이 없을 때는 빈 구역을 만들지 않고 기본 동작만 보여 준다. |
| [Bear](<https://bear.app/faq/how-to-use-tags-in-bear/>) | 사이드바에서 부모 태그 아래 하위 태그를 계층으로 표시한다. | 기능군을 묶고 자주 쓰는 도구를 찾을 때 계층을 한 단계로 제한한다. |
| [Craft](<https://www.craft.do/blog/craft-update-3-7-3>) | 페이지·컬렉션 보기·폴더를 별표로 표시할 수 있다. | 고정 자동화와 기본 명령에 같은 실행 행을 쓰되 동작과 열기의 차이를 보인다. |
| [Notion](<https://www.notion.com/help/navigate-with-the-sidebar>) | 바로가기와 최근·즐겨찾기 목록을 나누고 하단에 상시 접근 항목을 둔다. | 시작 동작과 최근 작업을 분리하고 설정은 스크롤과 독립시킨다. |
| [Fantastical](<https://flexibits.com/fantastical/help/calendar-sets>) | 캘린더 묶음을 저장해 현재 맥락에 필요한 목록만 바꿔 본다. | Now와 All Tools는 같은 도구 상태를 다른 밀도로 보여 주고 선택을 기억한다. |
| [OmniFocus](<https://support.omnigroup.com/documentation/omnifocus/universal/4.7.1/en/perspectives/>) | Mac의 관점 막대는 이름과 아이콘이 있는 탭을 제공하며 즐겨찾기를 바꿀 수 있다. | 탐색은 이름과 심벌을 함께 두고 사용자 지정 순서와 선택 상태를 보존한다. |
| [Ulysses](<https://help.ulysses.app/en_US/ulysses-library>) | 기본 라이브러리는 일부 구역만 켜고 설정에서 필터와 구역을 추가할 수 있다. | 시작 화면은 간결하게 두고 도구 그룹과 통계 표시는 사용자가 선택한다. |
| [Todoist](<https://www.todoist.com/help/todoist/features/add-a-project-label-or-filter-to-favorites-in-todoist-zezDfvSK>) | 프로젝트·라벨·필터가 즐겨찾기 한 구역에 모인다. | 도구 종류와 무관하게 고정된 항목을 일관된 순서로 배치한다. |
| [Slack](<https://slack.com/intl/en-gb/help/articles/360043207674-Organise-your-sidebar-with-customised-sections>) | 사용자 지정 구역마다 별도 필터와 순서를 적용한다. | 수동으로 정한 명령 순서와 자동으로 정렬되는 최근 작업을 섞지 않는다. |
| [Asana](<https://help.asana.com/s/article/navigation-and-display>) | 기본 저장 검색 목록은 사이드바가 아니라 검색창을 눌러 접근한다. | 모든 명령을 상시 나열하는 대신 주 동작 이후의 나머지 동작을 한 번에 펼친다. |
| [Safari](<https://support.apple.com/guide/safari/group-tabs-ibrwa2d73908/mac>) | 도구 막대와 사이드바에서 탭 그룹을 만들고 열 수 있다. | 사이드바를 숨겨도 대체 진입점에서 같은 도구로 이동 가능하게 한다. |
| [Apple Mail](<https://support.apple.com/en-ge/guide/mail/mlhl6e39ca4a/mac>) | 사이드바와 즐겨찾기 막대가 같은 즐겨찾기 메일상자 목록을 공유한다. | 중복된 표시용 배열을 두지 않고 원본 도구 식별자로 이동한다. |
| [NetNewsWire](<https://netnewswire.com/help/mac/5.1/en/smart-feeds.html>) | Today·All Unread·Starred를 서로 다른 조건의 자동 목록으로 제공한다. | 조치할 항목은 최근 작업과 분리해 문제가 있을 때만 표시한다. |
| [Agenda](<https://agenda.com/manual/en/keyboard-shortcuts-overview/>) | ⌘숫자로 개요에 접근하고 포커스에 따라 사이드바를 키보드로 이동한다. | 표시 순서와 ⌘숫자 매핑을 일치시키고 사이드바의 기본 키 탐색을 보존한다. |

## 런처·키보드·자동화 (22)

| 앱 · 공식 근거 | 공식 문서에서 확인한 동작 | AOM에 적용할 판단 |
| --- | --- | --- |
| [Raycast](<https://manual.raycast.com/action-panel>) | 선택한 항목에 맞춰 ⌘K 동작 목록을 열고 단축키도 그 자리에서 편집한다. | 선택 대상과 현재 ↩ 동작을 맞추고 보조 동작은 ⌘K로 묶는다. |
| [Alfred](<https://www.alfredapp.com/help/features/>) | 일반 결과와 파일 전용 검색을 분리하고 선택 항목에 Universal Actions를 연결한다. | 기본 목록은 빠르게 훑도록 하고 파일·명령 등 범위를 좁혀도 입력한 문구는 보존한다. |
| [LaunchBar](<https://obdev.at/resources/launchbar/help/InstantSend.html>) | 선택한 텍스트나 파일을 받아 앱·폴더 등 다른 대상으로 전달한다. | 먼저 대상이 무엇인지 확인시킨 다음 보낼 수 있을 때만 Send To 단축키를 노출한다. |
| [Quicksilver](<https://www.qsapp.com/manual/getting-started/concepts-and-terminology/>) | 대상·동작을 고르고 필요한 경우에만 세 번째 인자를 받는다. | 열기·실행·추가 입력을 구별하고 필요한 단계만 앞으로 가져온다. |
| [Monarch](<https://www.monarchlauncher.com/>) | Superlinks는 동적 입력값을 받는 웹사이트·앱 명령을 제공한다. | 검색어로 매칭한 빠른 링크의 목적지를 알아보기 쉽게 하고 입력 공간은 지킨다. |
| [Homerow](<https://homerow.app/>) | 화면 요소에 키보드 라벨을 붙여 마우스를 움직이지 않고 고른다. | ⌘를 누를 때 현재 보이는 순서와 일치하는 번호 힌트를 보인다. |
| [Shortcat](<https://shortcat.app/docs/features/selection>) | 검색 필드 아래 결과와 짧은 힌트·⌘숫자 점프를 함께 제공한다. | 검색·목록의 글자 시작선을 맞추고 바로 실행할 수 있을 때만 숫자 힌트를 표시한다. |
| [KeyClu](<https://sergii.tatarenkov.name/apps/keyclu/>) | 전면 앱의 메뉴에 등록된 단축키를 요청할 때만 보여 주며 노출 한계를 설명한다. | 실제 사용할 수 있는 키만 표시하고 권한 부족을 단축키 없음과 구별한다. |
| [KeyCue](<https://help.keycue.ergonis.com/hc/en-us/articles/23090906791452-How-to-start-with-KeyCue>) | 전면 앱과 macOS 시스템의 단축키를 분리하고 검색을 지원한다. | 화면 전용 동작과 전역 단축키를 구분한다. 같은 키 힌트를 두 동작에 붙이지 않는다. |
| [BetterTouchTool](<https://docs.folivora.ai/docs/configuration/global-vs-app-specific/>) | 전역 트리거와 활성 앱 전용 트리거를 구분한다. | 표시된 대상·적용 범위를 확인한 뒤 동작을 실행하고 화면 이동 시 이를 초기화한다. |
| [Keyboard Maestro](<https://wiki.keyboardmaestro.com/manual/Palettes>) | 활성 앱이나 충돌에 맞는 매크로 팔레트를 따로 보여 준다. | 현재 대상에서 사용할 수 있는 동작만 열고 충돌·비활성 상태를 감추지 않는다. |
| [Automator](<https://support.apple.com/en-gb/guide/automator/aut96c894557/2.10/mac/15.0>) | 두 동작 사이에 View Results를 넣어 그 단계의 데이터를 확인한다. | 실행 전 확인과 실행 후 결과를 분리하고 결과가 없을 때도 상태를 설명한다. |
| [Keysmith](<https://www.keysmith.app/>) | 마우스와 키보드로 한 작업을 메뉴·항목 등의 매크로 단계로 녹화한다. | 실행 결과가 예상되도록 기술적 식별자 대신 실제 동작명과 대상을 쓴다. |
| [Hammerspoon](<https://www.hammerspoon.org/docs/hs.chooser.html>) | hs.chooser는 주 제목·보조 텍스트·이미지·유효성을 나누고 선택 시 고유 값을 돌려준다. | 행은 안정된 ID로 식별하고 비활성 항목에는 실행 대신 이유를 표시한다. |
| [Espanso](<https://espanso.org/docs/matches/forms/>) | 입력과 선택지를 섞은 폼을 필요한 경우에만 띄우고 폼 크기를 제한할 수 있다. | 추가 인자 입력은 해당 화면에만 열고 긴 필드 때문에 기본 화면이 밀리지 않게 한다. |
| [TextExpander](<https://textexpander.com/learn/using/snippets/advanced-snippet-elements/advanced-fill-ins>) | 동일한 필드 이름은 값을 공유하며 선택 목록·선택 섹션·날짜 입력을 제공한다. | 같은 질문을 중복하지 않고 초안과 실제 전송을 분리한다. |
| [Apple Shortcuts](<https://support.apple.com/guide/shortcuts-mac/navigate-the-action-list-apdc33e4f4da/mac>) | 동작 목록을 범주·검색어로 좁히고 즐겨찾기와 세부 정보를 제공한다. | 선택적 상세 보기와 범위별 검색을 유지하고 목록 자체를 먼저 보여 준다. |
| [Spotlight](<https://support.apple.com/guide/mac-help/mchl4d69efd3/mac>) | 탐색 모드와 종류·저장 위치 등의 필터로 검색 범위를 좁힌다. | 검색창 한 줄에서 현재 범위를 확인·변경하고 결과가 비면 전체로 돌아갈 길을 준다. |
| [Karabiner-Elements](<https://karabiner-elements.pqrs.org/docs/manual/configuration/configure-simple-modifications/>) | 대상 기기를 먼저 고르고 키를 변경한 뒤 EventViewer로 실제 결과를 확인한다. | 현재 선택 대상과 적용 동작이 일치하는지 검증하고 설명과 실행을 같은 데이터에 연결한다. |
| [Witch](<https://manytricks.com/witch/help/index.html>) | 창 전환기 안에서 다른 앱으로 건너뛰고 창 닫기·최소화 등을 실행한다. | 키보드로 대상과 동작 사이를 이동하되 원래 선택·스크롤을 잃지 않도록 한다. |
| [Superkey](<https://superkey.app/>) | Seek는 화면의 글자를 찾아 클릭하고 해당 기능에 필요한 녹화 권한의 목적을 따로 밝힌다. | 권한이 필요한 기능은 이유와 함께 그 상황에서만 안내한다. |
| [Mac Mouse Fix](<https://macmousefix.com/>) | 누른 버튼에 스크롤·드래그 방향을 조합해 실행할 실제 시스템 동작을 예시로 보여 준다. | 복합 키나 제스처는 기호만 나열하지 말고 일어날 동작을 함께 명시한다. |

## 캡처·클립보드·파일·규칙 (20)

| 앱 · 공식 근거 | 공식 문서에서 확인한 동작 | AOM에 적용할 판단 |
| --- | --- | --- |
| [CleanShot X](<https://cleanshot.com/features>) | 캡처 직후 작은 오버레이에서 공유·고정 | 보관함을 떠나지 않는 선택 작업 |
| [Shottr](<https://shottr.cc/>) | 캡처에 바로 주석·OCR·QR 읽기 | 텍스트 인식은 관련 캡처에서 명시적 실행 |
| [ScreenFloat](<https://www.eternalstorms.at/ScreenFloat/>) | 화면 위 고정과 Shots Browser 역할을 분리 | 도구와 라이브러리를 다른 영역에 배치 |
| [Snagit](<https://support.techsmith.com/hc/en-us/articles/41235700761101-How-do-I-Open-the-Recents-Tray-in-Snagit-Editor>) | 편집기에서 최근 캡처 트레이를 열어 비교 | 편집 중 필름스트립에서 인접 결과로 이동 |
| [Capto](<https://www.globaldelight.com/capto/features>) | 스크린샷과 녹화를 스마트 폴더로 구분 | 파일 종류를 앞에서 구분하되 같은 검색 유지 |
| [Screen Studio](<https://screen.studio/create/screen-recorder-with-automatic-zoom>) | 녹화 후 클릭이 일어난 지점 중심으로 자동 확대 | 녹화 중에는 중지와 상태만 강조하고 편집은 뒤로 |
| [Paste](<https://pasteapp.io/help/paste-on-mac>) | 미리보기와 출처·시각을 나란히 표시, 핀보드 별도 보존 | 내용을 먼저, 출처는 짧은 보조 정보로 표시 |
| [PastePal](<https://docs.indiegoodies.com/pastepal/Mac/windows>) | 바로 붙이는 사이드 창과 전체 보관함 분리 | 선반을 여는 동작과 보관함 필터의 역할 분리 |
| [Maccy](<https://maccy.app/>) | 단축키로 기록 검색과 선택 | 검색 후 방향키·Return 경로 유지 |
| [Copy ’Em](<https://apprywhere.com/ce-mac.html>) | 텍스트·이미지 일괄 붙이기와 즐겨찾기 목록 | 선택 항목의 대기열 추가와 고정을 구분 |
| [PasteNow](<https://apps.apple.com/us/app/pastenow-instant-clipboard/id1552536109>) | 목록이 빈 경우와 검색 결과가 없는 경우에 안내 | 기록 없음과 조건 불일치에 다른 복구 버튼 |
| [Yoink](<https://eternalstorms.at/yoink/mac/>) | 옮길 내용을 임시 선반에 모으고 Finder처럼 복사 가능 | 파일 보관과 실제 이동을 분명하게 구분 |
| [Dropover](<https://dropoverapp.com/>) | 선반 아래에 바로 쓸 수 있는 동작 배치 | 파일 옆에 열기·복사 등 맥락 작업 유지 |
| [ForkLift](<https://www.binarynights.com/index.html>) | 양쪽 경로를 보며 이동·복사, 즐겨찾기 보존 | 두 창 모드에서 출발지와 목적지를 동시에 확인 |
| [Commander One](<https://commander-one.com/manage-files/>) | 두 패널과 작업 큐 분리 | 파일 탐색과 진행 중인 전송을 구분 |
| [HoudahSpot](<https://www.houdah.com/houdahSpot/>) | 결과에 일치하는 텍스트 강조 및 템플릿 지원 | 검색한 글과 적용 중인 조건만 강조 |
| [Hazel](<https://www.noodlesoft.com/manual/hazel/work-with-folders-rules/manage-rules/>) | 파일별 적용 규칙과 시각을 실행과 따로 확인 | 대상과 조건을 먼저 보고 승인·실행 분리 |
| [Default Folder X](<https://www.stclairsoft.com/DefaultFolderX/index.html>) | 최근 경로·즐겨찾기에 빠르게 접근 | 반복해서 여는 폴더와 최근 파일을 첫 화면에 |
| [DEVONthink](<https://www.devontechnologies.com/blog/20240102-reuse-search-devonthink-smartgroup>) | 검색 범위를 지정해 스마트 그룹으로 재사용 | 검색 범위와 일시적 검색어를 구분 |
| [Eagle](<https://www.eagle.cool/blog/post/adobe-bridge-alternative>) | 선택한 이미지 속성과 폴더 정보를 오른쪽 인스펙터에 노출 | 선택 항목이 있을 때만 상세 정보 표시 |

## 오디오·디스플레이·메뉴 막대·집중 (21)

| 앱 · 공식 근거 | 공식 문서에서 확인한 동작 | AOM에 적용할 판단 |
| --- | --- | --- |
| [SoundSource](<https://rogueamoeba.com/support/manuals/soundsource/?page=application-adjustments>) | Applications: 앱마다 볼륨·출력·효과를 조절한다. | 현재 출력은 따로 두고 앱별 항목에 음량과 경로를 나란히 노출한다. |
| [Audio Hijack](<https://www.rogueamoeba.com/support/manuals/audiohijack/?page=masteringsessions>) | Mastering Sessions: 그리드에 블록을 놓으면 기본 연결을 구성한다. | 처음에는 익숙한 시스템 경로를 보여주고 고급 연결 편집을 별도 단계로 둔다. |
| [Loopback](<https://www.rogueamoeba.com/support/manuals/loopback/?page=monitors>) | Monitors: 기본 채널을 자동 대응시키며 배선은 개별 수정할 수 있다. | 시스템 기본 출력과 사용자 지정 앱별 출력을 구분한다. |
| [eqMac](<https://eqmac.app/>) | System Audio Processing: 헤드폰 프리셋·앱 믹서·플러그인을 구분한다. | 믹서와 기기 효과의 조회 동선을 나누고 프리셋은 해당 효과 옆에 둔다. |
| [iStat Menus](<https://bjango.com/help/istatmenus7/historygraphs/>) | History graphs: 표시하는 값에 맞춰 그래프의 스케일을 조정한다. | 요약 수치가 먼저 보이도록 하고 기록 차트는 상세 보기로 둔다. |
| [Stats](<https://github.com/exelban/stats/blob/master/README.md>) | README: 모듈별 위젯을 선택해 메뉴 막대에 측정값을 표시한다. | 감시 기능 자체와 화면의 위젯 표시를 분리한다. |
| [Ice](<https://icemenubar.app/>) | Menu Bar Manager: 숨긴 아이콘을 별도 줄에서 열고 검색한다. | 실제 순서 지도와 구성 편집의 역할을 나누고 검색을 유지한다. |
| [Bartender](<https://www.macbartender.com/>) | Own your menu bar: 검색·키보드 실행을 지원하며 화면 기록 권한이 없으면 앱 아이콘을 사용한다. | 검색은 아이콘 확보 여부와 무관하게 제공하고 실제 아이콘 권한은 필요할 때만 요청한다. |
| [BetterDisplay](<https://github.com/waydabber/BetterDisplay>) | Unlock your displays: 디스플레이 그룹별 영상 조정값을 동기화할 수 있다. | 단일 기기 변경인지 그룹에 적용되는지 조작 전에 명시한다. |
| [DisplayBuddy](<https://displaybuddy.app/docs/presets>) | Presets: 여러 모니터의 설정을 저장하고 메뉴에서 다시 적용한다. | 현재 구성과 저장한 프리셋을 별도 표시하고 적용·복귀를 가깝게 둔다. |
| [Lunar](<https://lunar.fyi/pro>) | Lunar Pro: 원본 화면 밝기를 바꾸면 동기화 모드가 외부 화면에 반영한다. | 입력 원본과 실제 적용 대상을 구분해 상태로 표시한다. |
| [MonitorControl](<https://github.com/MonitorControl/MonitorControl>) | README: 익숙한 기본 키와 사용자 단축키로 외장 화면을 조작한다. | 새 조작법을 강요하지 말고 시스템 키와 직접 조작의 피드백을 맞춘다. |
| [Rectangle](<https://rectangleapp.com/>) | Rectangle: 화면 가장자리 드래그와 단축키로 창을 정렬한다. | 배치 미리보기와 키보드 경로가 같은 결과를 내도록 한다. |
| [Magnet](<https://magnet.crowdcafe.com/>) | Window manager for Mac: 드래그·단축키·메뉴 막대가 같은 창 배치를 호출한다. | 여러 진입점이 있어도 같은 동작에 같은 이름을 쓴다. |
| [Moom](<https://manytricks.com/moom/help/whatsnew.html>) | What’s New in Moom 4?: 저장 배치의 위치를 드롭 영역으로 선택할 수 있다. | 지도에서 목표 위치를 보여주고 선택한 항목에서 바로 이동한다. |
| [Swish](<https://highlyopinionated.co/swish/>) | Swish for macOS: 트랙패드 제스처에 대응하는 키보드 명령이 있다. | 드래그 외에 키보드와 명시적 이동 동작을 유지한다. |
| [One Thing](<https://sindresorhus.com/one-thing.html>) | One Thing: 메뉴 막대에 작업 하나만 올린다. | 메뉴 막대에는 현재 결정해야 할 상태 하나를 우선한다. |
| [Session](<https://stayinsession.com/changelog>) | Changelog: 세션 종료 전에 미리 알리고 단축키로 시작·회고를 지원한다. | 현재 단계와 다음 동작을 붙이고 별도 설정은 접는다. |
| [HazeOver](<https://hazeover.com/>) | Distraction Dimmer: 선택한 창은 살리고 배경 창은 어둡게 한다. | 비활성 상태의 설정과 실제 적용 중 상태를 명도와 문구로 구분한다. |
| [AlDente](<https://apphousekitchen.com/aldente-overview/features/>) | AlDente Features: 충전 중·유지·방전 중을 메뉴 막대에서 구분한다. | 기능 사용 여부와 실제 동작 상태를 다른 단어로 표시한다. |
| [Dato](<https://sindresorhus.com/guides/show-next-meeting-menu-bar-mac>) | How to Show Your Next Meeting: 다음 회의 제목과 남은 시간을 메뉴 막대에서 보여준다. | 상태 줄에 대상과 현재 값을 함께 놓는다. |

## 큰 목록·지연 로딩·제어 밀도 (15)

| 앱 · 공식 근거 | 공식 문서에서 확인한 동작 | AOM에 적용할 판단 |
| --- | --- | --- |
| [DataGrip](<https://www.jetbrains.com/help/datagrip/data-editor-and-viewer.html>) | 결과 표의 한 페이지 분량과 페이지 이동을 분리한다. | 런처가 표시하는 상위 8개만 결과 객체로 만들고 전체 자료의 순위는 지킨다. |
| [DBeaver](<https://dbeaver.com/docs/dbeaver/Data-Editor-preferences/>) | 한 번에 가져올 행의 수와 다음 묶음을 읽는 시점을 따로 정한다. | 큰 목록은 화면에 필요한 묶음부터 준비하고 필터의 검색 범위는 줄이지 않는다. |
| [Visual Studio Code](<https://code.visualstudio.com/updates/v1_42>) | 설정한 편집기 수를 넘으면 가장 오랫동안 쓰지 않은 편집기를 닫는다. | 현재 페이지를 보호하고 자주 왕복하는 페이지는 기존 5개 캐시에 남긴다. |
| [Zed](<https://zed.dev/docs/reference/all-settings>) | 단일 파일로 이동할 때 임시 미리보기 탭을 사용할 수 있다. | 파일 탐색의 일시 선택과 실제로 연 문서를 구분하고 선택을 옮길 때 이전 미리보기를 취소한다. |
| [IntelliJ IDEA](<https://www.jetbrains.com/help/idea/searching-everywhere.html>) | 입력 전에는 최근 파일을 보여주고 탭으로 검색 대상을 좁힌다. | 검색어 없이 열었을 때에는 최근 항목을 먼저 보여주고 선택한 범위에서만 공급자를 호출한다. |
| [iTerm2](<https://iterm2.com/documentation-menu-items.html>) | Open Quickly는 탭 이름뿐 아니라 세션과 관련된 여러 필드에서 찾는다. | 제목과 보조 경로를 함께 찾되 제목이 우세하면 결과를 바꿀 수 없는 필드 계산을 건너뛴다. |
| [Google Chrome](<https://support.google.com/chrome/answer/12929150?hl=en>) | 쓰지 않는 탭의 자원을 회수하며 탭 표시 자체는 남긴다. | 모듈의 진입점은 고정하고 비활성 페이지의 무거운 뷰만 필요할 때 재생성한다. |
| [Firefox](<https://support.mozilla.org/en-US/kb/unload-tabs-reduce-memory-usage-firefox>) | 탭을 닫지 않고 메모리에서 내리는 동작을 제공한다. | 화면 자원을 내리는 동작과 모듈 동작 자체를 끄는 동작을 구분한다. |
| [Microsoft Edge](<https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/sleepingtabsenabled>) | 오디오 재생 등 유용한 백그라운드 작업은 절전 대상에서 제외한다. | 보이지 않는 계측 화면의 갱신만 줄이고 녹화와 오디오 경로는 유지한다. |
| [Vivaldi](<https://help.vivaldi.com/desktop/tabs/memory-saver/>) | 열린 탭 묶음과 작업 공간 단위로도 대기 상태로 전환한다. | 페이지 안의 개별 카드마다 타이머를 늘리지 않고 상위 페이지 활성 상태를 공유한다. |
| [Final Cut Pro](<https://support.apple.com/guide/final-cut-pro/control-playback-quality-ver2fd7a8b94/mac>) | 뷰어에서 낮은 해상도 재생을 선택할 수 있고 원본은 별도로 유지한다. | 캡처 갤러리는 축소 이미지를 사용하고 실제 내보내기와 편집은 원본을 사용한다. |
| [Lightroom Classic](<https://helpx.adobe.com/lightroom-classic/desktop/process-and-develop-photos/develop-module-options.html>) | 가벼운 미리보기로 편집하다 100% 확대 시 원본으로 전환한다. | 캡처에서 화면 맞춤과 원본 크기를 구분해 필요한 순간에만 원본을 읽는다. |
| [Logic Pro](<https://support.apple.com/guide/logicpro/freeze-tracks-lgcpf1cbfd51/mac>) | 변경이 끝난 트랙을 고정해 무거운 효과를 재생할 때마다 다시 계산하지 않는다. | 정적인 설정 미리보기는 입력이 바뀔 때만 계산하고 실시간 계측과 분리한다. |
| [Ableton Live](<https://help.ableton.com/hc/en-us/articles/22998838817820-Committing-Audio-in-Live>) | 처리 결과를 임시로 쓰는 Freeze와 새 오디오로 만드는 동작을 구분한다. | 오디오 설정의 임시 미리보기와 실제 적용을 구분해 보기만 해도 실행 상태가 바뀌지 않게 한다. |
| [MainStage](<https://support.apple.com/en-us/101938>) | 오디오 버퍼 크기 변경의 지연과 부작용을 실제 패치에서 함께 확인하도록 한다. | 체감 속도 개선은 동일 데이터에서 작업 시간과 결과 일치 여부를 함께 측정한다. |
