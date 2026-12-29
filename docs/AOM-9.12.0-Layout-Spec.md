# AOM 9.12.0 화면 재배치 명세

**먼저 바꿀 곳은 첫 화면의 순서다.** Today에서는 승인 요청 다음에 다음 일정을, Capture에서는 실행 버튼 바로 밑에 사진을, Clipboard에서는 찾은 항목 옆에 원문을 보여 준다. 큰 캡슐은 유지하되 무엇을 누르면 무엇이 바뀌는지 위치로 구별한다.

기준: 9.11.0 `8742267e`의 `AllOfMacOS/Views/`(아래 파일명의 기준 경로), `~/aom-9.5/astra-9.12/pics/`의 제공 이미지 64장, `origin/codex/9.12-remove:docs/removed-9.12.0.md`(`69981f7f`에서 확인). **지금**은 사진, **변경**은 제거 후 목표다. pt는 구현 기준이며 PNG의 창 그림자까지 잰 픽셀 수가 아니다. CI 사진으로 바탕화면이 비치는 정도는 판단하지 않는다.

## 1. 진단

사진 키: `01 W/D` = `tab01-1213x782-dark-w0.png`, `01 S/L` = `tab01-980x652-light-w0.png`. W는 사이드바 열림, S는 자동 접힘. L/D는 light/dark. 별도 창은 `menubarpanel`, `launcher`, `settings`의 `-light-w1.png`와 `-dark-w1.png`가 본체다. 각각의 `w0`은 뒤의 Today다. 특히 `settings-light-w0.png`의 대기 두 줄은 단일 요청과 다른 경우다.

| 사진과 위치 | 눈에 걸리는 점 → 판단 |
|---|---|
| 01 W/D, S/L · 날짜 밑부터 화면 중간 | 바로가기 다섯 개와 Mac 수치 다섯 개가 잇달아 서서 일정이 세 번째에야 나온다. S 하단에는 Focus와 Keep Awake 윗부분만 걸친다. 다음 일을 위로 올린다. |
| 02 W/L, S/D · 편집기 위와 아래 | 이름·연필·핀·Run·더보기·스위치가 한 줄 끝까지 빽빽하다. 그 밑 When 줄도 버튼 셋이다. S에선 Last Runs의 결론이 잘린다. 단계와 실행 결과를 잇는다. |
| 03 W/D, S/L · 두 디스플레이 아래 | 지도와 여섯 배치 그림은 이 화면에서만 볼 수 있는 좋은 구조다. 다만 More Options가 Dock을 예고한다. 제거 후 남는 내용과 맞춘다. |
| 04 W/L, S/D · 상단과 Today 1 옆 | 찍기 여섯 개와 설정 메뉴 두 개가 같은 크기의 회색 버튼이다. 가장 선명한 선택은 썸네일 크기 M이다. 오늘 사진 한 장 오른쪽은 비고 S에서는 어제 사진 첫 줄의 상단만 보인다. |
| 05 W/L, S/D · 보드 탭 오른쪽 | 검색이 오른쪽 원문 위에 있고 결과는 왼쪽에 나온다. 돋보기 모양의 의미 검색은 도구 막대 반대편에 있다. `Release checklist`가 목록·제목·원문에 반복된다. 원문을 자르지 않고 탐색과 읽기를 나눈다. |
| 06 W/L, S/D · 믹서 오른쪽 | 꺼진 믹스의 수치가 목록에도, Saved Level에도, Signal Path에도 나온다. 58%는 현재 출력, 95%는 Music의 저장값인데 둘의 관계보다 패널 경계가 먼저 보인다. |
| 07 W/L, S/D · All 오른쪽 | 분류 목록 옆 Quick Toggles가 3+3+2라 마지막 두 개만 커진다. 바로 아래 Display의 파란 그림이 켜진 Desktop Icons와 경쟁한다. S에서 Helper 버튼이 하단에 걸린다. |
| 08 W/D, S/D · 요약과 로그 | Last 7 Days, The last seven days, Event Log 옆 Last 7 Days가 같은 기간을 세 번 말한다. 합계와 일별 막대 사이가 먼 반면 하단의 추천 모듈은 로그만큼 무겁다. |
| 09 W/L, S/D · File invoices 아래 | 폴더와 규칙 이름 다음에 실제 문장, 바로 아래 현재 파일과 목적지가 보인다. 한 건인 예제 아래 여백은 여러 건의 자리다. 표를 늘려 채우지 않는다. |
| 10 W/D, S/L · Selection Bar 오른쪽 | 켜기·위치·이름이 미리보기보다 먼저 두 층을 차지한다. 가운데 실제 바는 작고 왼쪽의 파란 스위치 열이 먼저 보인다. S에서 Look Up 행이 개수 줄 위로 일부만 보인다. |
| 11 W/L, S/D · Drop Files Here와 하단 | 실제 놓는 곳은 약 48 높이인데 도구 버튼은 64다. 최근 파일과 즐겨찾기의 바닥도 다르다. Servers가 사라지면 이 높이 관계가 더 두드러진다. |
| 12 W/L, S/D · Session | 시간자와 시작은 명료하다. 그 아래 자동 시작 하나가 한 줄을 독차지한다. 실행 중 타이머 둘이 메모보다 아래라 S에서 존재도 보이지 않는다. |
| 13 W/L, S/D · 검색 밑 | 지도 아래 경고와 세 앱은 잘 연결된다. 그 위에는 네 탭·도움·설정·검색·프리셋이 두 줄에 뒤섞인다. 앱 이름과 실제 순서를 보여 주는 면은 유지한다. |
| menubarpanel W1 L/D · 왼쪽 Now | 지금과 다음 두 건, 고리 한 줄, 짧은 수치와 네 동작이 구별된다. 정보량이 다른데도 행 수를 맞추려 늘리지 않아 좋다. |
| 같은 W1 · 두 번째 System | 기기 경고 18%가 건강 점수 96에서 가장 멀다. CPU·메모리 등 네 수치와 아래 여섯 수치의 글자 시작점이 다르다. 짧은 화면에서 경고가 늦게 보인다. |
| 같은 W1 · 세 번째 Tools, 네 번째 편집 | 빠른 명령 4+1에서 Measure Screen 하나 옆이 통째로 빈다. 바로 아래 Edit Controls는 가장 멀다. 편집의 빼기·크기 손잡이는 다른 역할이다. |
| launcher W1 L/D · 검색 아래 | 입력란이 주인공이다. 아래 왼쪽에 아래 화살표가 그림과 문장 끝으로 두 번 보인다. 창 구조를 바꿀 이유는 없다. |
| settings W1 L/D · General | `Choose how AOM starts and gives feedback`이 별도 행이고 Feedback 제목만 하단에 걸린다. Launcher 행마다 같은 명사가 반복된다. 설정 이름과 검색 경로는 보존한다. |

**제거 후 경계.** Touch Bar 제어, Dock 창 미리보기, 활성 Dock 아이콘 클릭 동작, 마지막 창 닫을 때 종료, ⌘Q 길게/두 번, Music 자동 열림 차단, Server watch의 항목·설명·검색 결과·빈 제목·구분 간격을 함께 걷는다. 창 전환기·지도 속 Dock·일반 Dock 자동 숨김·음악 재생 앱·원격 전송/동기화는 남는다. Launchpad, Send OSC Message, Post Distributed Notification은 새 동작 목록에서 제외한다. 저장한 자동화의 해당 자리는 `No longer in AOM`으로 남기고 실행만 건너뛴다. 순서·식별자·사용 여부·매개변수를 보존한다. 제거한 설정을 Changed, 초기화, 복원, 추천 또는 빈칸 채우기용 버튼으로 되살리지 않는다.

## 2. 공통 규칙 9개

1. **한 화면에 주인공 하나.** 이름은 기본 도구 막대에서 한 번. 본문 첫 132pt 안에 실제 대상이나 직접 조작을 시작한다. 상태 한 줄은 수치·권한·실패처럼 결정이 달라질 때만 쓴다. 긴 설명은 대상 옆 ⓘ로 연다.
2. **가용 폭과 높이를 따로 본다.** 사진 기준 W 본문 약 `1213−236−48=929`, S는 `980−48=932`. S에서 덜 보이는 건 주로 세로 130이다. 자동 접힘과 수동 복원은 유지한다. 아래 폭 조건은 창 폭 대신 실제 안쪽 폭에 적용한다. S에서 사이드바를 다시 열면 약 696으로 다시 배치한다. 저장 폭·선택·스크롤 기준 항목은 그대로 둔다.
3. **큰 조작은 크게 둔다.** `AOMControlModule.swift`의 `AOMModuleFace`/`AOMModuleToggle`/`AOMChoiceRow`는 최소 64, 원판 40. `AOMWorkTabs`는 44, 필터 32, 보통 명령 30~36, 아이콘 누름 면 최소 28×28. 한 묶음은 가장 긴 항목에 맞춰 높이를 키우고 열부터 줄인다. 단순 압축이나 글자 축소로 맞추지 않는다.
4. **캡슐은 한 동작의 경계다.** 켜기·선택·실행은 그림, 이름, 상태, 빈 곳까지 눌린다. 읽는 숫자·표·설명·원문에는 별도 캡슐이 없다. 목록에서 행 선택과 스위치, 즐겨찾기, 끌기 손잡이는 서로 다른 대상이다. 끝의 작은 스위치만으로 주 기능을 조작하게 만들지 않는다.
5. **선보다 간격으로 묶는다.** 본문 좌우 24, 막대 밑 16, 작업 사이 20, 제목 아래 8, 묶음 안쪽 16, 동급 조작 사이 8~12. 제목과 본문 첫 글자, 오른쪽 수치 끝을 맞춘다. 독립 크기 조절 경계만 한 줄. 설정·시트의 낮은 행은 기존 시스템 경계 허용. 카드 안에 카드를 쌓지 않는다.
6. **색은 뜻이 있을 때만 쓴다.** 주 실행 하나, 선택, 켜진 원판에만 강조색. 단순 메뉴는 중립색과 펼침 표시. 경고·실패는 기호와 말, 실제 앱 그림과 데이터 계열은 출처를 유지한다. 누르는 순간 채움만 바꾸고 클릭에 파란 테두리를 덧그리지 않는다. 키보드 초점은 별도다.
7. **한 번만 비치게 한다.** `aomPageGround` 위에 `AOMColor.pane`·`module`을 쓰고 도구 막대·사이드바는 시스템에 맡긴다. `aomScrollEdge()`는 스크롤 때만 읽을 면을 만든다. `AOMRadius` 8/12/18/26, 기본 캡슐·원형 외에 임의 둥글기, 색 띠, 발광, 그라데이션, 반짝이, 빈 띠를 추가하지 않는다.
8. **글자는 역할별로 키운다.** 시스템 스타일로 작업 제목 17, 그룹 15, 행·조작 13, 부가 정보·단축키까지 최소 12. 큰 수치만 SF Rounded, 바뀌는 값은 등폭 숫자. 가장 넓은 값으로 열을 잡고 이유·오류는 줄바꿈한다. 0, 미측정, 지난 값, 저장만 된 값은 서로 다르게 쓴다.
9. **전체 명령은 막대에, 선택의 동사는 대상 옆에.** 화면 전환·전역 검색·추가·보기는 도구 막대, 범위·필터는 목록 앞, 복사·편집은 선택 옆이다. 본문 `AOMPageHeader`는 최대 세 동작. 접는 행은 이름과 내용 요약 전체가 버튼이며 `AOMFoldButton`/`AOMDisclosureCardStyle`과 기존 저장 상태를 쓴다. 지금 한 번에 되는 일은 그대로 한 번에 한다. 확인·권한 요청을 추가하지 않는다.

## 3. 화면별 재배치

A는 이번에 먼저, B는 여력이 있으면, C는 다음 검토까지 그대로 둔다. **제거된 항목 자리 정리는 등급과 무관하게 필수**다. 도식은 `지금 -> 변경`. `/`는 다음 줄, `|`는 나란한 영역, `>`는 펼침, `~`는 스크롤 아래다. 선이나 별도 상자를 그리라는 뜻이 아니다. 별도 언급 없는 상태·메뉴·키·개인 배치는 유지한다.

### 01 Today · A · 효과 큼 / 위험 중간(조건부 순서와 초점)

```text
1213×782  날짜 날씨      요청       -> 날짜 날씨  집계       요청 + 열기
          빠른 실행 x5  ...         -> 빠른 실행 x5  ...
          Mac 수치 x5               -> 다음 일정 + 세션 | 이름별 사용량 표
          일정 | 사용량 / 활동      -> 일정 계속        | 최근 활동  Recap
          세션 / 만든 것 일부       -> Mac 수치 x5 + 차트 > / 만든 것 ~
980×652   날짜 날씨      요청       -> 날짜 날씨  집계       요청 + 열기
          실행 x5 / Mac x5          -> 실행 x5 / 일정 + 세션 | 사용량 표
          일정 | 사용량 / 활동      ->           일정 계속 | 최근 활동
          세션 잘림 ~               -> Mac 수치 x5 / 만든 것 ~
```

- 날짜·집계와 작은 날씨 버튼 하나, 한 건의 대기와 그 버튼을 한 높이(최소 48)에 둔다. 여러 건·긴 제목이면 날짜 밑에 기존 `waitingRows`와 전체 보기. 막힘·승인을 추천보다 앞에 둔다. 빠른 실행은 기존 순서·키·끌기·64 높이·끝의 전체 보기 유지.
- `lists`를 `AOMTodayMacStrip` 위로 옮겨 일정 시작을 약 88pt 당긴다. 2열은 기존 `todayTwoColumns` 760 기준, 열 사이 20, 시작선 일치. 일정+진행 3줄부터 좌측 전용, 0~2줄이면 기존처럼 사용량을 짧은 쪽 위에 한 번만 둔다. 한 열에서는 대기→바로가기→현재/다음과 사용량→활동→Mac 순으로 스크롤한다.
- Focus·Keep Awake·캘린더 접근은 맨 아래 여백 대신 Up Next 제목 옆 30~32 높이로, 안 맞으면 제목 바로 아래에 흐르게 둔다. 일정이 없어도 가능한 시작 버튼은 남긴다. 일정 5건 뒤 Show All/Show Less, 활동의 Recap, 표의 앱 이름·5시간·7일·추가 기간·측정 시각·새로고침·재설정 안내·행 팝오버 유지. Mac은 접지 않고 폭 560 이상 한 줄, 차트는 기존 펼침. 그 뒤 Made Today·시간자·선택 섹션·Customize Today. 사용자 설정으로 빠진 자리는 0pt다.
- **파일:** `Today/AOMTodayPage.swift`의 `AOMTodaySection.body/lists/nowAndNext/offers`, `AOMTodayLayout`, `AOMTodayAgentLine`. `Today/AOMTodayCards.swift`의 `AOMTodayActions`, `AOMTodayWorkCard`, `Today/AOMTodayMacStrip.swift`의 `AOMTodayMacStrip`, `MenuBar/AOMAgentUsageCard.swift`의 `AOMAgentTable` 재사용. 관찰 객체와 시계는 하나만 둔다.

### 04 Capture · A · 효과 큼 / 위험 중간(도구 폭·선택·권한)

```text
1213×782  막대: 검사 설정 검색       -> 막대: 타이머 2s v  더보기 v  검사 설정 검색
          영역 창 전체 스크롤        -> 영역  창  전체  스크롤  텍스트  녹화
          텍스트 녹화 타이머 더보기  -> 범위+건수       선택 동작   S M L List
          필터 / 오늘 1   | 날짜    -> 오늘 1    사진 + 이름/시간    | 날짜
          어제 5          | 날짜    -> 어제 5    사진 벽             | 날짜
980×652   4+4 / 필터                -> 막대: 타이머 더보기 검사 설정 검색 / 6개 실행
          오늘 1 / 어제 윗부분 ~    -> 필터 / 오늘 1 / 어제 사진 더 보임 ~
          하단 키                   -> 하단 선택 동작 또는 키
```

- 여섯 즉시 실행과 두 메뉴를 분리한다. 도구 막대에 타이머 값과 More를 각각 32~36 높이의 독립 메뉴로 둔다. 메뉴 안의 카운트다운 시작·시간 선택, All-In-One·QR·측정·이전 영역·열고 주석·복사 텍스트 추가를 유지한다. Library에서만 이동하며 Studio의 막대를 밀지 않는다.
- 본문 폭 928 이상이고 막대에 두 메뉴가 **모두 노출**될 때만 `6×148 + 5×8 = 928` 한 줄, 높이 최소 64. 영역은 주 실행 채움, 나머지는 중립. 키는 그대로 두고 두 줄 이름에 맞춰 행 높이가 늘 수 있다. 녹화 전제 조건·경고가 길거나 막대가 넘치면 두 메뉴를 원위치해 기존 8개 `4+4`(최소 648) 또는 `2×4`로 돌아간다. 전역 모듈 최소 폭은 바꾸지 않는다. 한 줄이면 최대 72pt를 사진으로 돌린다.
- 범위 다섯 개와 건수, 단일 Quick Look/복수 Save N, S/M/L/List는 한 줄 32부터. 녹화 중 배너·권한 해결·미저장 복구는 가리지 않는다. 날짜마다 묶고 한 장을 억지로 늘리거나 다음 날짜와 섞지 않는다. 원본 비율·날짜 탐색·일괄 선택·하단 복사/저장/주석·키 안내·하단 자 설정 유지. **⇧⌘6은 계속 화면 위 기록 띠**다.
- **파일:** `CaptureStudioView.swift`의 `CaptureStudioView.libraryPage/captureTiles/tile/selfTimerMenu/moreMenu/filterBar/gallerySection`. `AOMModuleGrid(even: true)`, `AOMModuleFace`, `AOMScopeBar`, `AOMPictureWall`, `Capture/CaptureDayRail.swift`의 `CaptureDayRail` 재사용. 두 배치 모두 같은 명령과 `capture.tools` 안내 대상을 쓴다.

### 05 Clipboard · A · 효과 큼 / 위험 중간(검색 범위와 선택)

```text
1213×782  막대: 저장 선반 보기 설정 레시피 추가 의미검색 -> 저장 선반 보기 설정 레시피 추가
          보드 +           | 검색 필터    -> 검색  의미검색  필터   | 출처 제목   복사 ...
          고정 목록        | 출처 제목    -> 보드 + 범위           | 원문/그림
          기록 계속        | 원문 태그    -> 고정 / 기록 계속      | 태그 메모 / 상세 >
980×652   보드 +           | 검색 필터    -> 검색 의미검색 필터    | 출처 제목   복사 ...
          고정 / 기록      | 제목 / 원문  -> 보드 + / 고정 / 기록  | 원문 / 태그 메모 상세 >
```

- 왼쪽에서 찾고 오른쪽에서 읽는다. 기본 목록 폭 440(저장 범위 260~640). List에서는 `pageColumn`의 공용 상단을 분리해 **목록 안**에 검색·의미 검색·Filters(36), 8 아래 보드·개수·추가·조건부 범위(32)를 고정한다. 결과만 스크롤한다. 의미 검색은 상태가 보이는 독립 버튼이다. 안쪽 폭 400 미만 또는 긴 번역이면 검색 한 줄, 그 아래 의미 검색과 필터, 보드는 기존 가로 탐색. 필터 해제·매치 수·All Lists/This Pinboard를 보존한다.
- 오른쪽은 16 안쪽에서 52 이상 출처·이름 편집·종류·시각과 Copy·기존 보조 동작·더보기로 시작한다. 12 아래 원문·색·파일·그림을 제 크기로, 태그·메모는 그 뒤 12. 자동 제목이 원문 첫 줄과 같아도 원문은 건드리지 않는다. Details에서 개수·출처·시간·보드 등을 열고, 보기 메뉴의 Inspector가 옆에 있으면 한 번만 표시한다. 여러 항목이면 기존 선택 요약·일괄 동작으로 바뀐다.
- Gallery·빈 결과·검색 중에도 검색창이 사라지면 안 된다. 그때는 두 탐색 줄을 전체 폭 위에 놓는다. 검색 입력 뷰를 결과 유무로 교체하지 말고 같은 포커스와 조합 문자열을 유지한다. 저장 차단·잠금 경고와 복구는 양쪽 위, 저장/일시중지·선반·보기·레시피·추가는 기존 막대. 레시피는 반짝임 없는 시스템 기호로 구별한다. ⇧⌘V는 그대로다.
- **파일:** `ClipboardStudioView.swift`의 `ClipboardStudioView.pageColumn/header/meaningSwitch/boardBar/library/detailPane/detailHeader`, `Clipboard/ClipboardBoardChrome.swift`의 `ClipboardSearchBar`, `ClipboardPinboardTabs`, `AOMModuleKit.swift`의 `AOMListDetail`. 기존 `ClipboardPanelState`, `AOMBarAction`을 공유한다.

### 07 System Tools · A · 효과 큼 / 위험 중간(분류·즐겨찾기·상태)

```text
1213×782  This Mac   개요 차트 통계   -> This Mac   개요 차트 통계 / 필요 시 경고
          분류 | 빠른 조작 3+3+2      -> All  Quick Toggles  Display ... Tweaks
               | 화면 도구 3          -> 빠른 조작 4+4 / 화면 도구 3
               | 전원 안내 / 케이블   -> 전원 안내 + 해결 / 케이블
980×652   분류 | 3+3+2 / 3            -> 분류 한 줄 / 4+4 / 3
               | Helper 버튼 걸침 ~   -> 전원 안내 + 두 버튼 / 케이블 ~
```

- 두 번째 사이드바 168과 간격 20을 도구에 돌린다. `categoryList`의 순서·전체·선택을 상단 36 높이 텍스트 범위로 옮긴다. 선택에만 채움, 원래 기호는 전체 분류 메뉴에도 표시한다. 다 안 맞을 때는 수평 스크롤과 끝의 이름 있는 분류 메뉴, 선택 항목은 보이는 위치로. 검색은 계속 전 분류를 대상으로 하고 해제하면 이전 분류로 돌아간다.
- 기본 8개에 한해 안쪽 926 이상에서 `4×224 + 3×10`, 높이 최소 64. 이보다 좁으면 해당 묶음은 2열, 두 개도 안 맞으면 1열이다. 별표 자리 28을 빼고 긴 이름이 안 맞을 때도 동일하다. 즐겨찾기·장치 유무·검색으로 개수가 다르면 기존 가변 그리드를 쓴다. Display 등 다른 묶음의 최소 228은 그대로다.
- 확인된 On만 강조 원판, Off는 중립, 기기 선택·수치·미확인은 말과 해당 동작으로 구분한다. 별은 따로 누르고 나머지는 전부 큰 버튼이다. 상단 개요/차트/메뉴바 통계, 이전 결과·재시도·경고, Read Again 유지. 전원 정보 불가 사유 두 줄은 왼쪽, Helper 켜기·상태 새로고침은 오른쪽 32로 같은 묶음에, 안 맞으면 바로 밑에 둔다. 케이블 세부는 기존 펼침으로 연다.
- **파일:** `SystemToolsView.swift`의 `SystemToolsView.categoryList/tools/toggleGrid/grid`, `SystemToolsProjection`, `SystemToolsTiles.swift`의 `SystemToggleTile`, `SystemToolTile`, `SystemHealthCard.swift`의 `SystemHealthCard`. `AOMScopeBar`와 `AOMModuleGrid`를 재사용하고 검색·고정 순서와 `exposesToggle` 판정은 바꾸지 않는다.

### 10 Text Actions · A · 효과 큼 / 위험 낮음(모의 동작과 실제 스위치 구별)

```text
1213×782  동작 목록 | Selection Bar    켜기  -> 동작 수 + 목록 | Selection Bar   켜기
                    | 위치 / 이름            ->                | 미리보기 + 읽기 전용 모의
                    | 미리보기 + Edit        ->                | 예문과 바 / 결과 + Edit
          수 / 하단 | More Options           -> 하단 목적지    | 위치  이름 / 조건 / 더보기
980×652   동작 일부 | 켜기 / 위치 이름       -> 수 + 동작 스크롤 | 켜기 / 미리보기 + Edit
          수 / 하단 | 미리보기 / 더보기      -> 하단 목적지      | 위치 이름 / 더보기 ~
```

- `Selection Bar` 상태·ⓘ와 전체 켜기 220×64 바로 밑 12에 `stage`를 둔다. 예문 종류 7개는 32, 모의 읽기 전용은 Preview 제목 옆. 예문과 실제 크기의 바가 들어가는 가운데 영역은 최소 96, 아래에 선택 동작·설명·Edit. 예문을 눌러도 실제 앱에서 실행하지 않는다.
- 위치와 이름 모듈을 미리보기 아래 12, `248×2+10` 이상이면 2열, 아니면 세로. 꺼져도 배치 수정 가능. 상태 알림은 미리보기 곁에, 켜졌을 때 트리거는 펼쳐 둔다. 꺼졌을 때만 트리거가 More Options로 들어가며 시간·복사 대체·단축키도 거기서 연다.
- 왼쪽은 기존 폭, 44 행의 선택·사용·순서 손잡이를 분리한다. 개수는 Actions 제목 오른쪽으로, 이동 명령은 목록 끝에 유지한다. 스크롤의 마지막 항목이 이동 줄 뒤에 가려지지 않도록 하단 여유 8. Selection Bar·Excluded Apps·Click Hints는 계속 바로 연다.
- **파일:** `TextActions/TextActionsPage.swift`의 `TextActionsPage`, `TextActionsDetails.swift`의 `TextActionsBarDetail.body/presentationControls`, `TextActionsPreviewBox.swift`의 `TextActionsPreviewPane`·`TextActionsPreviewBox`. `AOMModuleToggle`, `AOMChoiceRow`, `AOMModuleGrid`, `AOMDisclosureCardStyle` 재사용.

### 11 Files · A · 효과 큼 / 위험 낮음(드롭 영역과 선택)

```text
1213×782  상태  Show Shelf  Two-Pane  Tools -> 상태  Show Shelf  Two-Pane  Tools
          놓기 48                           -> 놓기 84      Add Files  Shelf Options >
          최근 2       | 즐겨찾기 3         -> 최근 파일       | 즐겨찾기 + Relink
          도구 4 / Servers                  -> 도구 4 / In Finder / More Options > / 활동 ~
980×652   놓기 48 / 최근 | 즐겨찾기         -> 놓기 84 / 최근  | 즐겨찾기
          도구 4 / Servers 일부 ~           -> 도구 4 / In Finder / 더보기와 활동 ~
```

- `FilesServersSection`의 제목·내용·위아래 전용 간격까지 제거한 자리에 다른 상태 카드를 넣지 않는다. 빈 선반의 최소 높이 48→84, 좌우 16. 드래그 중 놓을 곳과 원본 유지 안내가 나타나도 아래 목록은 움직이지 않는다. 항목이 있으면 기존 가로 선반과 조작을 쓴다. Show Shelf는 헤더 한 곳, Add Files와 Shelf Options는 놓는 곳 옆이다. 꺼짐·접근성 안내와 해결은 선반 앞에 둔다.
- `FilesAdaptiveColumns`의 316×2+12 이상 두 열. 제목과 목록 시작선, 하단 키 안내와 폴더 추가/기본값 복원의 **바닥**을 맞춘다. 두 열의 실제 내용 중 큰 높이만 쓰며 빈 행으로 채우지 않는다. 최근 다운로드/스크린샷 범위·경로·새로고침·Quick Look, 누락된 즐겨찾기 Relink와 제거는 유지한다. 좁으면 최근→즐겨찾기 순이다.
- 64 이상 네 도구는 Compare·Archives·Convert Media·Remote and Sync, 안 맞으면 2+2. 다음은 In Finder, More Options(열기/저장·예외·디스크 이미지), 활동. Inspector를 열어도 선택한 파일과 경로를 보존한다.
- **파일:** `Files/FilesPage.swift`의 `FilesPage`와 `favoritesSection`, `Files/FilesPageSections.swift`의 `FilesShelfSection`, `FilesShelfDropZone`, `FilesRecentSection`, `FilesRecentList`. `Files/FilesFloatingPanels.swift`의 `FilesAdaptiveColumns`, `Files/FilesToolDirectory.swift`의 `FilesToolDirectory`, `Extras/InFinderSection.swift`의 `InFinderSection` 재사용.
