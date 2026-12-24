# AOM 9.3 — UI references

The 9.3 spec ("AOM 9.3 명세서") was written from 474 sources, gathered in 12 rounds and checked by the session that
wrote it; each is one row below, under the item of the spec it backs, with that session's own words in Korean for the
pattern and for what it means for AOM. Items are listed here as they are built. What was taken from them is said at the
head of each part; where AOM does something else, it says so and why. All were read for behaviour and layout only: no
code was copied from any of them, and no decompiled code was used.

## 작업 목록을 하나로 (28)

One list of what takes a while, `AOMJobs`, and one row for it, `AOMJobFoot`, used by backups, folder comparison and
copying, ZIP and archives, media conversion, the two-pane browser and Remote & Sync.

Taken: no sign of anything in the first second and a place in the list after ten (L05-01); one bar for all passes of a
job, with the count in the work's own units (L05-04); the question in the row while the others go on (L03-02); Stop that
says "Stopping…" at once and Force Stop ten seconds later; a rounded time left that moves in steps; how it ended, each
failure with its reason and a button that tries only those again; no message at the end where the row is in view.

Not taken: pausing and reordering tasks (WinSCP). Nothing in AOM waits long enough for its turn that an order would
matter, and a paused copy holds files half-way. A task's row doesn't fade by itself either: one that ended well goes when
it was seen, one that had trouble stays until it is closed.

| | Source | Pattern | For AOM |
| --- | --- | --- | --- |
| L03-02 | [WinSCP · Background Operations Queue List](https://winscp.net/eng/docs/ui_queue) | 전송 하나가 한 줄이고, 줄 안에서 멈춤·재개·취소·순서 바꾸기·지금 실행을 해요. 끝난 줄은 흐리게 잠시 남아요. | AOM의 모든 오래 걸리는 일을 작업 목록 한 곳에 모으고, 답이 필요한 일은 창을 띄우는 대신 그 줄을 "답 필요"로 바꿔요. |
| L05-01 | [AWS Cloudscape · Feedback mechanisms 패턴](https://cloudscape.design/patterns/general/user-feedback/) | 걸리는 시간으로 표시와 조작 차단을 함께 정해요: 1초 미만은 표시 없음, 1~10초는 누른 버튼 안 스피너, 10초 넘으면 진행 막대와 함께 다른 화면으로 가도 되게 풀어 줘요. | AOM 공용 규칙으로 두고, OCR처럼 짧은 일은 버튼 안 스피너로, 저장 공간 검사·백업·원격 전송은 10초를 넘으면 자동으로 "진행 중" 목록으로 넘겨 시트를 닫아도 되게 해요. |
| L05-04 | [GNOME HIG · Progress Bars](https://developer.gnome.org/hig/patterns/feedback/progress-bars.html) | 여러 단계나 여러 파일도 막대는 하나로 합치고, 예상보다 오래 걸리면 100%에서 멈춘 채 "거의 끝났어요"라고 적어요. 별도 진행 창은 쓰지 않아요. | 백업(목록 읽기→복사→SHA-256 확인)을 막대 하나로 합쳐 "1,240개 중 860개 복사"로 적고, 백업·원격 전송의 전용 진행 시트는 없애 줄 안 막대로 바꿔요. |
| L05-05 | [GNOME Files(Nautilus) · 파일 작업 버튼과 팝오버 커밋](https://lists.gnome.org/archives/commits-list/2015-July/msg01774.html) | 떠다니는 진행 창 대신 툴바에 작업 버튼을 두고 팝오버에 모든 작업을 쌓아요. 예상 총시간이 5초를 넘는 작업만 버튼을 띄우고, 창이 없으면 알림으로 넘겨요. | AOM 메인 창 툴바 오른쪽에 "진행 중" 버튼을 두고 예상 5초를 넘는 스캔·전송·변환만 나타나게 해요. 창이 닫혀 있으면 같은 목록을 메뉴 막대 패널에서 보여 줘요. |
| L05-16 | [JetBrains IntelliJ Platform · Progress text 지침](https://plugins.jetbrains.com/docs/intellij/progress-text.html) | 남은 시간을 1·2·3·5·10·15·20·30 중 하나로 올림해서 "약 10분 남음"으로 적어요. 예측이 안 되면 시간 대신 처리한 개수를 보여 줘요. | 백업·전송·내보내기의 남은 시간을 만드는 공용 함수를 하나 두고 이 여덟 값으로만 올림해서, 숫자가 초마다 흔들리지 않게 해요. |
| L05-23 | [GitHub Actions · 실행 취소 처리 순서](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-cancellation) | 취소를 누르면 세 단계로 세게 멈춰요: 스스로 마무리할 시간을 주고, 다시 재촉하고, 그래도 안 되면 강제로 끝내요. | 스크립트·홈브루·변환 작업의 중지를 누르면 줄이 곧바로 "멈추는 중…"으로 바뀌고, 10초가 지나면 "강제 종료" 버튼이 나타나요. 지금처럼 눌러도 반응 없는 중지가 사라져요. |
| L05-34 | [GitHub Actions · 실패한 작업만 다시 실행](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs) | 다시 실행 메뉴에서 "실패한 것만"과 "전부"를 나누고, 성공한 작업의 결과는 그대로 이어 써요. 자세한 로그를 켜고 다시 돌리는 체크도 함께 줘요. | 일괄 변환·원격 전송·백업이 끝난 줄에 "실패한 2개만 다시"를 첫 버튼으로, "전부 다시"는 메뉴에 둬요. 다시 할 때 "자세한 기록 남기기"를 켤 수 있게 해요. |
| L05-02 | [AWS Cloudscape · Progress bar 사용 지침](https://cloudscape.design/components/progress-bar/index.html.md) | 전역 진행 막대와 그 항목 자리의 작은 상태 표시를 짝지어, 알림을 닫아도 상태를 잃지 않게 해요. 일시적 실패에는 결과 자리에 재시도 버튼을 둬요. | 백업 세트·원격 연결·폴더 규칙 줄마다 오른쪽에 "42%" 또는 "실패 · 다시 시도"를 띄우고, 같은 작업이 "진행 중" 목록에도 나오게 두 곳을 한 상태로 묶어요. |
| L05-03 | [AWS Cloudscape · Flashbar 겹친 알림](https://cloudscape.design/components/flashbar/index.html.md) | 알림이 두 개째부터 한 줄로 접히고, 그 줄에 종류별 개수(오류·경고·성공·진행 중)를 적어 펼치기 전에 상황을 알려 줘요. | AOM 토스트가 여러 개 겹칠 때 하나로 접고 "진행 중 2 · 실패 1"을 적어요. 누르면 작업 목록이 실패부터 열려요. |
| L05-06 | [Windows 8 파일 탐색기 · 복사·이동 통합 창(Building Windows 8)](https://learn.microsoft.com/en-us/archive/blogs/b8/improving-our-file-management-basics-copy-move-rename-and-delete) | 모든 복사 작업을 창 하나에 모으고 작업마다 일시정지·계속·중지를 줘요. 믿기 어려운 남은 시간 대신 속도와 남은 양을 앞에 내세워요. | "진행 중" 목록의 원격 전송·백업·변환 줄에 일시정지와 중지를 두고, 기본 글은 "남은 3.2GB · 48MB/s"로, 남은 시간은 속도가 안정된 뒤에만 덧붙여요. |
| L05-07 | [Chrome · 다운로드 트레이](https://blog.chromium.org/2023/08/redesigning-chrome-downloads-to-keep.html) | 툴바 아이콘 둘레의 고리로 진행을 보여 주고, 끝나면 목록이 잠깐 열렸다 저절로 닫혀요. 목록은 최근 24시간만 담고 줄에서 바로 취소·재시도·폴더 열기를 해요. | AOM 메뉴 막대 아이콘 둘레에 진행 고리를 그리고, 누르면 최근 24시간 작업(변환·백업·녹화 내보내기)을 보여 줘요. 줄마다 Finder에서 보기·다시 시도·중지를 항상 보이게 둬요. |
| L05-08 | [Chromium 소스 · 완료 알림이 열리는 시점 커밋](https://github.com/chromium/chromium/commit/e3bbe35040ef2e71250f3eeb5c01841bc8c1d279) | 완료 창은 작업마다 뜨지 않고 진행 중이던 작업이 모두 멈췄을 때 한 번만 열려요. 전체 화면이면 나올 때까지 미뤄요. | 파일 여러 개를 압축·변환·정리할 때 토스트를 파일마다 띄우지 말고 마지막에 "18개 완료 · 2개 실패" 하나만 띄우고, 전체 화면이나 발표 중이면 끝날 때까지 미뤄요. |
| L05-09 | [Steam · Downloads 페이지 개편](https://store.steampowered.com/oldnews/88497) | 진행률에 받기뿐 아니라 디스크에 쓰는 단계까지 넣고, 멈춰 둔 항목은 흐린 막대와 %로 어디까지 했는지 남겨요. 대기 순서는 끌어서 바꿔요. | 녹화 내보내기와 압축 해제의 %에 마지막 파일 쓰기·검증까지 넣고, 작업 목록의 대기 줄은 손잡이로 끌어 순서를 바꾸게 하며, 메뉴에 "끝나면 파일 열기"를 둬요. |
| L05-10 | [Adobe Media Encoder · 인코딩 큐 관리](https://helpx.adobe.com/media-encoder/desktop/encoding-and-exporting/encode-export-video-audio.html) | "지금 항목 멈추기"와 "큐 전체 멈추기"를 다른 명령으로 나누고, 결과를 준비·완료·멈춤·실패·건너뜀 다섯 낱말로 통일해요. 상태를 누르면 그 항목의 로그가 열려요. | 일괄 변환·이미지 압축·일괄 OCR에서 중지를 누르면 "이 파일만 / 전부"를 나눠 주고, 다섯 상태 낱말을 AOM 모든 작업 목록에 똑같이 써요. |
| L05-11 | [Docker Desktop · Builds 보기](https://docs.docker.com/desktop/use-desktop/builds) | 작업 목록을 "진행 중"과 "지난 기록" 두 탭으로 나누고, 실패한 작업은 원본 탭이 오류 탭으로 바뀌어 원본의 틀린 줄 옆에 이유를 적어요. | AOM "작업" 화면을 진행 중/기록으로 나누고, 실패한 자동화나 스크립트를 열면 로그 대신 문제가 난 단계 카드와 이유가 먼저 보이게 해요. |
| L05-12 | [Android · Live Updates 상태 칩](https://developer.android.com/develop/ui/views/notifications/live-update) | 항상 떠 있는 칩은 진행 중이고, 사용자가 시작했고, 계속 봐야 하는 일에만 줘요. 글은 7자 안으로 쓰고, 다 못 보이면 아이콘만 남겨요. | 아일랜드에 올릴 작업을 이 세 조건으로 거르고(녹화·타이머·백업은 되고, 자동 폴더 규칙은 안 됨), 접힌 글은 "3:12", "62%"처럼 6자까지만 써요. |
| L05-13 | [Android · ProgressStyle 진행 알림](https://developer.android.google.cn/develop/ui/compose/notifications/progress-centric) | 막대 하나를 길이가 다른 구간으로 나누고 중요한 지점에 점을 찍어, 여러 단계 작업의 어디쯤인지 한 줄로 보여 줘요. | 백업 막대를 "목록·복사·확인" 세 구간으로, 집중 타이머 막대를 집중·휴식 구간으로 나누고 경계에 점을 찍어요. 실패한 구간만 빨갛게 칠해요. |
| L05-14 | [Red Hat PatternFly · Progress stepper 글쓰기 규칙](https://www.patternfly.org/components/progress-stepper/design-guidelines/) | 단계 제목의 시제로 상태를 말해요: 진행은 "~하는 중", 완료는 "~함", 실패는 "실패" 대신 "~하지 못함"으로 무엇이 안 됐는지 적어요. | 홈브루·백업·원격 동기화의 단계 글을 "목록 읽는 중 / 파일 복사함 / 권한을 확인하지 못함" 꼴로 한 표에 모아 모든 작업이 같은 말투를 쓰게 해요. |
| L05-17 | [JetBrains IntelliJ Platform · Progress bar 조작 버튼](https://plugins.jetbrains.com/docs/intellij/progress-bar.html?from=) | 막대 오른쪽에 아이콘 버튼만 두고, 마우스를 올리면 막대 아래 세부 글 자리가 "일시정지", "중지" 같은 이름으로 바뀌어요. 멈춘 동안에는 그 자리에 "일시정지됨"이 남아요. | 메뉴 막대 패널처럼 좁은 작업 줄에 아이콘만 두되 별도 툴팁 대신 둘째 줄 글을 바꿔 이름을 알려 주고, 키보드 포커스에도 똑같이 반응하게 해요. |
| L05-18 | [Buildkite · 실행 중 로그 묶음](https://buildkite.com/resources/changelog/367-improvements-to-log-groups-for-running-builds/) | 지금 도는 단계만 저절로 펼쳐지고 끝나면 접히며 다음 단계가 열려요. 스피너 대신 초가 올라가는 시간과 자라는 막대를 붙여요. | 홈브루 업데이트와 스크립트 실행 창에서 전체 로그를 한 덩어리로 쏟지 말고 단계별로 접어, 도는 단계만 펼치고 옆에 "0:42"를 올려요. |
| L05-19 | [Fluent 2 · Progress bar 사용 지침](https://fluent2.microsoft.design/components/web/react/core/progressbar/usage/) | 막대 아래 상태 글에 "기다리지 않으면 어떻게 되는지"를 적고, 막대가 시작 버튼이 있던 자리를 대신했다가 취소하면 버튼으로 돌아가요. | "검사 시작" 버튼 자리를 막대로 바꾸고 아래에 "이 창을 닫아도 계속돼요" 또는 "Mac을 재우면 멈춰요"를 적어, 다음 조작을 망설이지 않게 해요. |
| L05-20 | [Carnegie Mellon 연구 · Rethinking the Progress Bar(UIST 2007)](https://www.chrisharrison.net/projects/progressbars/ProgBarHarrison.pdf) | 끝부분에서 멈추는 막대가 가장 느리게 느껴져요. 초반 진행을 조금 아껴 두었다가 끝에서 빨라지게 하면 같은 시간도 짧게 느껴져요. | 백업·내보내기에서 마지막 검증 몫을 넉넉하게(예: 전체의 15%) 미리 잡아 99%에 멈춰 서지 않게 하되, 진행은 실제 처리량에서 계산해 거짓이 되지 않게 해요. |
| L05-21 | [SAP Fiori · Interaction timing](https://www.sap.com/design-system/fiori-design-web/v1-148/foundations/interaction/timing) | 진행 표시는 1초를 넘을 때만 띄우고, 한번 뜨면 최소 0.5초는 유지해서 깜빡임을 막아요. 10초를 넘으면 더 자세한 표시로 바꿔요. | 공용 진행 표시에 "1초 뒤 나타남, 0.5초 최소 유지"를 넣어 Files 새로 고침·클립보드 검색·OCR에서 스피너가 번쩍이지 않게 해요. |
| L05-22 | [Windows UX 가이드 · Progress Bars의 Cancel과 Stop](https://learn.microsoft.com/en-us/windows/win32/uxguide/progress-bars) | 누르면 처음 상태로 돌아가면 "취소", 한 일이 남으면 "중지"라고 적어요. 작업 도중에 되돌릴 수 없는 지점을 지나면 버튼 글을 취소에서 중지로 바꿔요. | 저장 공간 검사·검색은 "취소", 백업·원격 전송·일괄 변환은 "중지"로 통일하고, 압축 풀기는 원본을 지우기 시작하는 순간 버튼을 "중지"로 바꿔요. |
| L05-24 | [기계 안전 표준(IEC 60204-1) · 정지 범주 0·1·2 해설](https://machinerysafety101.com/2010/09/27/emergency-stop-categories/) | 정지를 세 가지로 정의해요: 바로 전원 끊기, 안전하게 멈춘 뒤 끊기, 멈춘 채로 준비 상태 유지. 비상 정지에는 앞의 두 가지만 쓸 수 있어요. | AOM 작업마다 정지 종류를 하나로 정해요: 자동화 전체 멈추기(⌃⌥⌘ 정지)는 즉시, 백업·전송은 쓰던 파일까지 끝내고, 녹화·타이머는 일시정지. 버튼 도움말에도 그대로 적어요. |
| L05-36 | [Buildkite · Build page 단계 목록](https://buildkite.com/docs/pipelines/build-page) | 단계를 순서 대신 상태로 묶어 실패와 입력 대기를 맨 위로 올리고, F 키로 다음 실패로 건너뛰어요. 건너뛴 단계는 로그를 열지 않아도 이유가 보여요. | 폴더 규칙·백업·이름 바꾸기 결과 목록에 "상태별로 묶기"를 넣고 F로 다음 실패로 가게 해요. 건너뛴 파일은 줄 안에 "같은 파일이 이미 있음"처럼 이유를 적어요. |
| L07-35 | [Temporal · Web UI: Compact 보기와 선 모양](https://temporal.io/blog/the-dark-magic-of-workflow-exploration) | 진행 상태를 색과 선 모양 두 가지로 나타내요. 재시도 중은 빨간 점선, 기다리는 중은 앞으로 흐르는 점선, 끝난 것은 실선이에요. | 작업 목록 줄 왼쪽 막대에 실선·점선·흐르는 점선을 써서 색 없이도 완료·재시도·대기를 알아보게 하고, 같은 파일 변환 40개는 "이미지 줄이기 ×40" 한 줄로 묶어 펼치게 해요. |
| L09-35 | [Allen & Heath dLive · Scenes: Crossfade 진행 표시](https://support.allen-heath.com/hc/en-gb/articles/39796743431697-Scenes) | 즉시 바꾸지 않고 0~20초에 걸쳐 옮기는 시간을 장면마다 정하고, 바뀌는 동안 장면 이름 칸 자체가 진행 막대가 돼요. 중간에 손대면 그 항목만 사용자 뜻을 따라요. | 장면이나 프리셋을 적용할 때 누른 행이 진행 막대로 바뀌게 해서 별도 창을 띄우지 않아요. 진행 중에 사용자가 창이나 볼륨을 만지면 그 항목은 건너뛰고 결과에 "2개는 직접 바꿔서 그대로 뒀어요"라고 써요. |

## 고르면 나오는 동작 막대 (26)

One list of actions, `AOMVerb` and `AOMBarAction`, from which the bar, the right-click menu, "…", the keys and
VoiceOver's actions are made, and one set of rules for choosing, `AOMListSelection`.

Taken: Space starts picking and Esc ends it, with a bar that says how many and always has its way out (L03-08); the bar
and the menu are one component in one order, with one set of names (L06-35); a table of menu, button, key and gesture for
every action, with nothing missing in the menu, checked by a test (L06-36, `docs/AOM-9.3-Actions.md`); two symbols and
"…" at the end of a row, "…" named for what it is about (L06-45); one Tab for a whole grid and arrows inside it (L06-67);
the thing first, then the action (L06-07); what doesn't fit goes into "…" in the same order, Copy last (L06-44); the bar
depends on kind, number and state (L06-39, L06-43); one level of submenus, and pictures' changes in one of them (L06-46);
the names of keys beside the buttons that do the same (L06-29); nothing that is only a gesture (L06-30).

Not taken: actions that stay in the menu in grey with a reason (L06-09). A menu with every verb of every kind of thing
would be forty lines long; AOM greys only what can be done again in a moment ("Copying…"). Digits and search inside a
menu (L06-16): macOS has both by typing. A ring of actions (L06-28), a bar that can be moved (L06-38), levels of detail
(L06-03) and an order by counted use (L06-34): each would make the bar differ from the menu, or from yesterday.

| | Source | Pattern | For AOM |
| --- | --- | --- | --- |
| L03-08 | [KDE Dolphin · Selection mode](https://docs.kde.org/trunk_kf6/en/dolphin/dolphin/dolphin-view.html) | Space를 누르면 고르기 모드가 되고, 아래에 고른 것에 쓸 동작 막대가 나와요. Esc로 나가요. | 캡처 갤러리, 클립보드 라이브러리, 선반에 같은 고르기 모드를 넣고, 아래 막대에 개수와 주 동작 셋, 나머지는 메뉴로 둬요. |
| L06-30 | [Swhidgets 연구 (ISS 2019) · 밀어야 나오는 숨은 버튼을 얼마나 아나](https://dl.acm.org/doi/10.1145/3343055.3359713) | 표시 없이 숨긴 동작은 아는 사람만 쓰니, 같은 동작을 보이는 경로에도 꼭 두기 | 클립 카드·Quick Access의 가리키면 나오는 버튼을 '맨 위 한 장은 항상 보이기 + 고른 카드 막대'로 바꿔요. 두 손가락 밀기 동작은 우클릭 메뉴에도 같은 이름으로 넣어요. |
| L06-35 | [Windows 앱 지침 · Command bar flyout: 먼저 뜨기와 불러서 뜨기](https://learn.microsoft.com/en-us/windows/apps/develop/ui/controls/command-bar-flyout) | 막대 하나를 두 상태로 쓰기. 고르면 '접힌' 주요 동작 줄만 포커스를 뺏지 않고 뜨고, 우클릭하면 같은 줄 아래로 나머지 메뉴가 펼쳐지기 | 클립·캡처·파일·핀이 한 부품(동작 막대)을 써요: 선택하면 5개 아이콘 줄, 우클릭하면 같은 줄이 맨 위에 붙은 메뉴. 두 곳의 순서와 이름은 완전히 같게 해요. |
| L06-36 | [Windows 앱 지침 · Contextual commanding for collections](https://learn.microsoft.com/en-us/windows/apps/develop/ui/controls/collection-commanding) | 목록 동작마다 '우클릭 메뉴 / 마우스 버튼 / 키 / 제스처' 네 칸 표를 채우고, 우클릭 메뉴에는 빠짐없이, 나머지는 빠른 길로만 두기 | 클립 카드, 캡처 카드, 핀, 선반, Quick Access의 동작을 이 네 칸 표로 정리해 빈칸을 없애요. 명세서에 화면별 표로 넣고 테스트로 검사해요. |
| L06-45 | [Nielsen Norman Group · Designing Effective Contextual Menus: 10 Guidelines](https://www.nngroup.com/articles/contextual-menus-guidelines/) | 동작이 1~2개뿐이면 …에 숨기지 말고 바로 보이고, … 앞에 관련 아이콘 몇 개를 꺼내 무엇이 들었는지 짐작하게 하기 | 목록 줄 끝을 '아이콘 2개 + …'로 통일하고 …의 툴팁을 '클립 동작', '핀 동작'처럼 대상 이름으로 바꿔요. 동작이 둘 이하인 줄은 …를 없애요. |
| L06-67 | [WAI-ARIA APG · Grid Pattern: 배치용 격자](https://www.w3.org/WAI/ARIA/apg/patterns/grid/) | 카드 묶음 전체를 Tab 한 번으로 만들고 화살표로 카드와 카드 안 버튼 사이를 움직여, 가리켜야 나오는 버튼도 키로 닿게 하기 | 캡처 갤러리 카드에서 → 를 누르면 카드 → 복사 → 저장 → … 순으로 들어가고 ↓는 아래 카드로 가게 해요. 포커스가 들어온 카드는 가리킨 것과 똑같이 버튼을 보여요. |
| L02-34 | [Ink & Switch Capstone · Peek 몸짓](https://www.inkandswitch.com/capstone/) | '열기'와 '엿보기'를 한 몸짓의 앞뒤로 만들어요. 벌리면 거의 전체 크기로 읽히고, 손을 떼지 않고 거꾸로 오므리면 열지 않고 돌아가요. | 캡처 갤러리와 클립보드 카드에서 트랙패드로 벌리면 그 자리에서 커지고 끝까지 벌리면 열리며, 도중에 오므리면 닫히게 하고, 키보드는 Space 누르고 있기로 같은 엿보기를 줘요. |
| L06-03 | [Magit Transient · Enabling and Disabling Suffixes](https://docs.magit.vc/transient/Enabling-and-Disabling-Suffixes.html) | 명령마다 1~7 단계를 매기고 메뉴는 기본 4단계까지만 보이기. 사용자는 메뉴를 연 자리에서 단계를 바꾸고, 키 하나로 숨은 명령을 잠깐 다 보기 | 캡처 카드·클립 카드의 동작 막대에 '기본/자세히' 단계를 두고, ⌥를 누르는 동안만 자세히 단계 버튼을 이어 보여요. 동작마다 '막대에 항상 보이기'를 그 자리에서 정해요. |
| L06-07 | [Kakoune · Why Kakoune: object then verb](https://kakoune.org/why-kakoune/why-kakoune.html) | 먼저 고르고(고른 범위가 바로 보임) 그다음 동작하기. 동작 전에 범위를 더하거나 빼며 고칠 수 있게 하고, 누른 키가 한 일은 짧은 상자로 알려주기 | 클립보드·캡처·Files 목록을 모두 '고르기 → 아래 동작 막대 → 실행'으로 통일하고, 막대에 '5개 선택'처럼 대상 수를 먼저 보여요. 삭제도 고른 줄이 강조된 뒤에만 눌러요. |
| L06-09 | [lazygit · VISION.md: 설계 원칙](https://github.com/jesseduffield/lazygit/blob/master/VISION.md) | 못 쓰는 메뉴 항목은 숨기지 말고 자리를 지킨 채 끄고, 누르면 '왜 안 되는지'를 알려주기 | 동작 막대와 우클릭 메뉴에서 '텍스트 추출'처럼 안 되는 동작은 흐리게 두고, 눌렀을 때 막대 위 한 줄로 '이 클립에는 이미지가 없어요'를 보여요. |
| L06-16 | [Blender · Menus: 숫자 선택과 메뉴 안 검색](https://docs.blender.org/manual/en/latest/interface/controls/buttons/menus.html) | 열린 메뉴의 줄은 1~0으로 바로 고르고 11번째부터는 ⌥+숫자, 스페이스를 누르면 그 메뉴 안에서만 검색 | 20개쯤 되는 캡처 카드 우클릭 메뉴와 창 배치 메뉴에 숫자 1~9를 옅게 적고, 메뉴가 열린 상태에서 글자를 치면 그 메뉴 항목만 거르게 해요. |
| L06-28 | [Blender 개발자 지침 · Layouts: Pie Menus](https://developer.blender.org/docs/features/interface/human_interface_guidelines/layouts/) | 방사형 메뉴는 8개까지, 안에 또 다른 메뉴나 팝오버를 넣지 않고, 상황이 바뀌어도 같은 항목은 늘 같은 자리에 | 마우스 가운데 버튼 동작 고리(또는 핀·캡처 카드의 빠른 고리)를 만들 때 8칸 고정으로 하고, 안 되는 동작은 빈 칸이 아니라 흐린 칸으로 남겨요. |
| L06-29 | [Lane 외 (IJHCI 2005) · 오래 써도 단축키로 넘어가지 않음](https://doi.org/10.1207/s15327590ijhc1802_1) | '오래 쓰면 알아서 단축키를 배운다'고 기대하지 말고, 아이콘 버튼 자체가 충분히 빠르고 이름이 보이게 만들기 | 단축키로만 되는 동작(핀 잠금 풀기, 런처 범위 바꾸기 등)을 목록으로 뽑아 모두 보이는 버튼을 붙여요. 키는 버튼 옆 옅은 글자로만 알려요. |
| L06-31 | [Signifiers in Transitions (CHI 2025) · 움직임으로 숨은 동작을 알려줄 수 있나](https://doi.org/10.1145/3706598.3713914) | 숨은 버튼을 전환 애니메이션 중 잠깐 보여주는 방법에 기대지 말기. 눈에 띄는 것과 '쓸 수 있다고 아는 것'은 달라요 | 카드가 열릴 때 버튼이 스치듯 보이는 연출은 넣지 않아요. 대신 첫 사용 때 고른 카드 아래에 이름 붙은 동작 막대를 그대로 남겨요. |
| L06-32 | [Hidden Toolbars 연구 (CHI 2016) · 숨은 툴바의 자리 기억 지름길](https://dl.acm.org/doi/10.1145/2858036.2858412) | 툴바를 숨겨야 한다면 '열기 → 찾기 → 누르기' 대신, 항목이 있는 가장자리 자리를 바로 밀어 실행하는 지름길 주기 | 화면 가장자리에 붙는 선반·막대(The Bar)는 아이콘 순서를 고정하고, 가장자리에서 해당 칸을 바로 눌러 들어가면 펼침 없이 실행되게 해요. 실행 전 0.2초 이름표를 띄워 실수를 막아요. |
| L06-34 | [Microsoft Office · Word 2003 사용 명령 통계](https://jensenharris.com/blog/no-distaste-for-paste-why-the-ui-part-7) | 막대에 올릴 동작은 느낌이 아니라 실제 사용 횟수로 정하기. 많이 쓰는 키가 있어도 버튼은 남겨 두기 | AOM 활동 기록으로 카드 종류별 상위 5개 동작을 세서 동작 막대 기본 구성을 정하고, 나머지는 '더 보기'로 보내요. 붙여넣기·복사는 키가 있어도 첫 자리를 지켜요. |
| L06-38 | [Adobe Photoshop Elements · Contextual Task Bar: 자리 고정·되돌리기·숨기기](https://helpx.adobe.com/photoshop-elements/desktop/workspace-and-environment/contextual-task-bar.html) | 작업 막대에 손잡이를 두어 끌어 옮기고, 막대의 … 안에 '자리 고정 / 제자리로 / 숨기기'를 함께 넣기 | 녹화 조절 막대·주석 편집기 막대에 손잡이와 … 메뉴를 붙여 모니터별 자리를 기억해요. 숨겨도 View 메뉴의 같은 이름으로 되살리게 해요. |
| L06-39 | [Adobe Illustrator · Contextual Task Bar: 고른 것에 따라 바뀌는 구성](https://helpx.adobe.com/illustrator/using/contextual-task-bar.html) | 막대 내용은 '고른 것의 종류 × 개수 × 상태'로 정하기. 여러 개면 묶기·정렬이, 연결이 끊긴 이미지면 다시 연결이 먼저 나오기 | 클립 1개(붙여넣기·편집·핀), 여러 개(합치기·이어 붙이기·보드로), 원본 없는 파일 클립(다시 찾기·제거)으로 막대 표를 만들고, 빈 화면에는 막대 자리에 시작 버튼을 둬요. |
| L06-41 | [Miro · Custom actions: 조건이 맞을 때만 보이기](https://developers.miro.com/docs/add-custom-actions-to-your-app) | 여러 개를 골랐을 때 동작은 '고른 것 전부가 조건에 맞을 때만' 보이게 하고, 설명은 80자까지, 한 개용/여러 개용을 따로 정하기 | 사용자 스크립트·텍스트 동작에 '언제 보일지' 조건(종류, 앱, 글자 수)과 '여러 개 가능'을 넣고, 섞인 선택에서는 '이미지 3개에만 적용' 줄로 이유를 알려요. |
| L06-43 | [Android 개발 문서 · Contextual action mode](https://developer.android.com/develop/ui/views/components/menus) | 목록에서 고르기를 시작하면 위쪽 막대가 '고른 개수 + 할 수 있는 동작 + 끝내기'로 바뀌고, 다 풀거나 동작을 하면 저절로 원래대로 | Files·ZIP·클립보드 목록에서 2개 이상 고르면 필터 줄 자리가 '3개 선택 · 복사 · 이동 · 삭제 · 해제 Esc'로 바뀌고, 동작이 끝나면 필터 줄로 돌아와요. |
| L06-44 | [Material Design 2 · App bars: 좁아질 때 넘치는 순서](https://m2.material.io/components/app-bars-top) | 막대가 좁아지면 덜 쓰는 동작부터 하나씩 … 안으로 들어가고, 가장 많이 쓰는 동작이 마지막까지 남기. 선택 상태에서는 막대 색도 바꾸기 | 작은 창에서 컨트롤이 말없이 사라지는 화면(캡처 툴바, 믹서, Files)에 공통 넘침 규칙을 넣어요: 우선순위 숫자를 매기고 못 들어간 것은 …에 같은 순서로 보여요. |
| L06-46 | [Nielsen Norman Group · Contextual Menus: Delivering Relevant Tools](https://www.nngroup.com/articles/contextual-menus/) | 우클릭 메뉴는 10~12개 아래, 자주 쓰는 순서로, 하위 메뉴는 한 단계까지만. 단축키를 옆에 적고 짝이 있는 명령은 함께 두기 | Quick Access 카드의 약 20개 메뉴를 12개로 줄여요: 회전·뒤집기·크기·압축은 '이미지 바꾸기' 한 묶음으로, 나머지는 사용 횟수 순서로 놓고 모두 단축키를 적어요. |
| L06-63 | [Google Docs · Tool finder](https://support.google.com/docs/answer/13466905?hl=en) | 메뉴 검색 창을 열면 빈칸에도 방금 문서에서 한 동작과 추천 동작을 먼저 보여주기 | ⌘K 동작 패널을 열면 맨 위에 '이 클립에 방금 한 동작' 2개를 두고, 맞는 동작이 없으면 '클립 안에서 찾기'로 이어지는 줄을 마지막에 놓아요. |
| L06-64 | [Gmail · Keyboard shortcuts 도움말 창](https://support.google.com/mail/answer/6594?co=GENIE.Platform%3DDesktop&hl=en) | 단축키 도움말 창 안에서 바로 단축키를 켜고 끄게 하고, 지금 꺼져 있어 안 되는 묶음을 표시하기. 선택 명령은 * + 글자로 한 가족으로 묶기 | 단축키 시트에서 꺼진 묶음(길게 누르기, 앱 안 한 글자 키)을 흐리게 보이고 옆에 켜기 스위치를 둬요. 클립 고르기 명령은 '* 이미지', '* 오늘' 묶음으로 만들어요. |
| L09-03 | [Elgato Wave Link 3.3 Beta · Mixer 도구 막대의 Listening to](https://help.elgato.com/hc/en-us/articles/50514969952401-Wave-Link-3-3-0-4334-Beta-2-for-Windows-Changelog) | 마우스를 올려야 보이던 아이콘을 없애고, 지금 듣는 것과 나가는 장치를 문장 꼴의 메뉴 두 개로 도구 막대에 늘 보여 줘요. | 클립보드·캡처 카드에서 hover로만 나오는 동작 중 가장 많이 쓰는 1개를 늘 보이게 빼고, Audio 도구 막대에는 "Playing on [AirPods Pro]" 메뉴를 고정해요. |
| L09-26 | [OBS Studio (PR #12735) · Audio Mixer 옵션 메뉴](https://github.com/obsproject/obs-studio/pull/12735) | 켜고 끄는 항목이 여러 개인 메뉴는 체크해도 닫히지 않게 만들고, 숨긴 항목은 "숨김 n개" 글자를 눌러 바로 펼쳐요. 같은 상태를 두 곳에서 바꾸면 반드시 서로 맞춰요. | 목록 보기 옵션(열, 그룹, 숨긴 항목)을 고르는 메뉴는 여러 번 눌러도 열려 있게 해요. 모든 목록 바닥에 "숨긴 앱 4개" 버튼을 두고 메뉴의 체크와 같은 값을 쓰게 해요. |
