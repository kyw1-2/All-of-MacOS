# AOM 7.36 — 16개 화면 전부 개편, 읽기·쓰기 실패에도 데이터를 지키는 저장소

```text
무엇을: 미착수 화면 10개, 분기 편집, UX-06~12, 리뷰 P1·P2, System Tools 캐시 검사, 디자인 스킬 점검(§5), 검토 1·2차(§7).
왜: "전부 수행해. 요청사항 단 한개도 남기지말고", "이것도 참고해서 디자인수정해", Codex 7.35 명세서, 수정현황 UX 표.
결과: 16개 화면 모두 구현(아래 표, design-board.json에서 생성). 테스트 954개 실행(통과 937, 건너뜀 17, 실패 0), 스냅샷 82장.
남은 것: 실기기 확인 16개(§8).
증거: CI 테스트 run 46891519366, 스냅샷 run 46889346104, 보드 검사 run 이 장부 커밋의 'AOM design board'(로컬 check 통과).
```

## 1. 상태 (원본: `docs/design-board.json`, `scripts/build-design-board.py table`의 출력)

구현 16 / 실기기 확인 0 / 부분 0 / 미착수 0

| # | 화면 | 상태 | 실기기 | 빠진 것 |
|---|---|---|---|---|
| 01 | Workspace | ● 구현 | — | — |
| 02 | Automation | ● 구현 | — | — |
| 03 | Window Tiling | ● 구현 | — | — |
| 04 | Capture | ● 구현 | — | — |
| 05 | Clipboard | ● 구현 | — | — |
| 06 | Audio | ● 구현 | — | — |
| 07 | System Tools | ● 구현 | — | — |
| 08 | Activity | ● 구현 | — | — |
| 09 | Folder Rules | ● 구현 | — | — |
| 10 | Text Actions | ● 구현 | — | — |
| 11 | Files | ● 구현 | — | — |
| 12 | Focus | ● 구현 | — | — |
| 13 | Menu Bar | ● 구현 | — | — |
| 14 | Settings | ● 구현 | — | — |
| 15 | Launcher | ● 구현 | — | — |
| 16 | Menu Bar Panel | ● 구현 | — | — |

## 2. 바뀐 화면

| 화면 | 이전 → 이후 | 근거 |
|---|---|---|
| Automation | If/Else 안 단계의 소속이 안 보임 → 단계마다 Then/Else 표시, 메뉴로 Else↔Then 이동·If 밖으로 이동, Add to Then… | `ActionTree.movedToOtherBranch`, `ActionCardView` |
| Window Tiling | 설정 행이 먼저 → 디스플레이 지도(적용 여부·디스플레이·구역 수·Edit Zones), 구역 세트 칩, 시작 카드, 고급 설정 접힘 | `ModernWindowSnappingView.mapHeight` |
| System Tools | 요약 카드 → 실시간 계기(프로세서·메모리·디스크, 2초 간격, "now"·"s ago"·%), 첫 두 측정 전에는 추세 없음 | `SystemMetricPanel` |
| Activity | 합계·순위가 먼저 → 차트와 그 아래 이벤트 로그, 구간 선택(←/→, Esc) 시 같은 구간만, 합계 접힘 | `StatisticsView` |
| Folder Rules | 조건·동작 편집기가 먼저 → 규칙 문장("When … and …, move it to …")과 결과표, 편집은 접힘(문제 있으면 열림) | `FolderRuleSentence`, `FolderRulesResultTable` |
| Text Actions | 설정 목록 → 미리보기 무대 먼저, 꺼져 있으면 "이 페이지에서만 실행" 안내 | `TextActionsPage` |
| Files | 옵션이 먼저 → 셸프·즐겨찾기·최근 파일 먼저(위치·시각·크기), 사라진 즐겨찾기에 Relink… | `FilesPage.relinkFavorite` |
| Focus | 카드 속 타이머 → 남은 시간 56 pt, 단계 이름+기호(색 없이 구별), 조작 한 자리, 오늘 띠(기록 없는 시간은 빈칸) | `FocusStage`, `FocusTodayBand` |
| Settings | 행 목록 → General 첫머리에 System/Light/Dark 견본(사이드바·선택 행·유리), 결과에 "General › Appearance" 경로, Back to Results(Esc), 닫았다 열어도 위치 유지 | `AppearanceSampleRow`, `SettingsSearchPath` |
| Launcher | 빈 검색도 큰 창 → 최근 항목의 작은 창(380 pt), 입력하면 결과+선택 대상 요약, 하단 왼쪽 "Open Safari", 오른쪽 키 | `shownHeight`, `footerSubject`, `rootSummary` |
| Menu Bar Panel | 타일 격자와 중복 바로가기 → 진행 중 세션, 출력, 고정 동작, 모듈 한 열(상태 문구: Getting ready / Needs Accessibility / Locked, allow the key) | `AOMPanelTileState` |
| Capture | 클릭으로만 확대 → = ⌘0 실제 크기, − ⌘9 맞춤, 100 %에서 화살표 이동(⇧ 4배), Esc 맞춤. 삭제 후 초점은 이웃 또는 빈 상태 버튼 | `CaptureStageKeys` |
| Workspace | 같은 실행 5줄 → 한 줄 "5 times", 펼치면 시각 5개 | `WorkspaceActivity.grouped` |

## 3. 리뷰 반영 (Codex, AOM-7.35 종합 개선 명세서) — 커밋 cfc6ca8

| ID | 수정 | 테스트 |
|---|---|---|
| P1-01 | 2FA 목록과 키체인 변경을 함께 되돌림, 읽지 못한 목록은 덮어쓰지 않음 | `AOM736Tests` 2개 |
| P1-02 | CLI 에이전트 질문은 맥 밖(에이전트의 모델)으로 간다고 표시, 이전 기록도 | 1개 |
| P1-04 | 처리 이력을 못 읽거나 못 쓰면 자동 실행 보류(Try Again / Start a New List), 수동 실행은 계속 | 1개 |
| P1-05·06 | 캡처 색인을 빈 목록으로 덮지 않음, 지운 캡처의 드래그 사본 폐기 | 1개 |
| P1-09~12 | 배포 경로 필터(AOMMenuBarNative·aomctl), 아키텍처·최소 macOS 표기, 스냅샷 실패 조건, perf-bench | 워크플로 |
| P1-13·14 | 시간 기록 Erase는 대기 중 저장 뒤에, 녹화 복구는 개별 등록 파일 | 1개 |
| P2-01~07 | 공유 확장 정리, Periphery 실패 구분, live-checks, XcodeGen 은퇴, 첫 실행 수동 경로, Quick Entry 안내 | 1개 |
| 화면 P1 | Clipboard 안내에서 VoiceOver로 Try Again, Audio 경로 오류 전체 문장(3줄), Settings 행 초점 | `AOM736ScreensTests` |

## 4. UX 표 (수정현황 명세서 §6)

| ID | 결과 | 확인 |
|---|---|---|
| UX-06 | Activity 차트·로그 연결, 빈 구간은 빈칸 | 테스트(축 이동, 띠) |
| UX-07 | Focus 세션 화면 | 테스트(단계 기호, 띠) |
| UX-08 | 분기 편집(이동 3종) | 테스트 |
| UX-09 | 검색 0건에서 키 무시, 무대 위 빈 상태와 Show Folder(7.34) + 삭제 후 초점 | 테스트 |
| UX-10 | 메타데이터 한 줄 3조각 이하(`AOMMeta.line`), 목록·문장은 쉼표, "Word — fragment" 라벨 3개 정리 | 소스 검사 |
| UX-11 | 숫자 `.system(size:)` 75곳 → 0곳. 26 pt 넘는 크기만 `AOMDisplaySize`에 이름 | 소스 검사 |
| UX-12 | `*Text` 고대비 변형(22 % 바탕에서 4.5:1 이상), `blueText`, 레일 2배, 빨간·파란 글자 정리 | 대비 계산 테스트 |

## 5. 디자인 스킬 점검 — 커밋 1f09800, 4a5ae5c, 935cd26

기준: Anthropic frontend-design(구조가 곧 정보, 빈 화면은 다음 행동을 권함, 생성형 디자인의 흔적), Vercel Web
Interface Guidelines(내용 처리, 제목, 초점·움직임), UI UX Pro Max(`--stack swiftui`, `--domain ux`, 차트).

| 기준 | 바뀐 곳 | 테스트 |
|---|---|---|
| 구조가 정보 | Activity 로그를 Today·Yesterday·날짜 아래로, 같은 입력·같은 결과의 연속 실행은 한 줄(횟수, 시간 범위) | `AOM736SkillTests` 3개 |
| 빈 화면은 권유 | Window Tiling 지도에 메뉴 막대·Dock, 구역 없는 디스플레이에 첫 세트의 구역 윤곽과 "Choose a set below to add them" | 2개 |
| 같은 선택은 한 번 | 구역 세트는 구역이 없을 때 카드, 있을 때 칩(이름·개수). Focus는 타이머 아래 Today 대신 This Week(세션·집중 시간·가장 많이 한 날), 기록 전엔 숨김 | 2개 |
| 위계 | Text Actions의 페이지 제목이 미리보기 무대 위로 | 1개 |
| 제목 형식 | 섹션 제목 83개·Settings 그룹 42개·런처 머리글을 title style로(런처 검색어 rawValue는 그대로) | 3개 |
| 내용 처리 | 설정 행 설명·Folder Rules 규칙 문장 2줄, Audio 채널 경로 2줄, "..."→"…", 곧은 따옴표→“ ” | 2개 |
| 데이터는 선 색 | Activity 막대는 Activity 색(선택은 강조색, 나머지 35 %), Focus 주간 막대는 Focus 색(오늘 진하게) | 1개 |
| 가운뎃점 줄이기 | Automation If 요약 "Then 2, Else 1", 메뉴 막대 패널 캡처 "Area, Window, Screen" | 소스 검사 |

## 6. Codex 화면 표 System Tools P2 — 캐시 검사 (커밋 4a5ae5c)

- 이전: Caches가 "Clear Caches?" 확인 뒤 `~/Library/Caches`를 목록·크기 없이 영구 삭제. 이후: 읽기 전용 검사 → 앱·크기
  목록(AOM 캐시 제외) → Cancel(Return 기본) 또는 고른 항목만 휴지통. "N folders macOS keeps private weren't read",
  "No caches to clear", "Couldn't read ~/Library/Caches"를 구분해 Start Scan 옆에 남긴다(다른 검사도). `clearDiskCache` 삭제.
- 테스트: `AOM736ScreensTests` 3개(임시 폴더 검사, 권한 0 폴더, 영구 삭제 경로 없음).

## 7. 검토 반영 — 1차 커밋 8a5ebbf(1f09800 스냅샷 검토 표), 2차 커밋 a297dd2와 테스트 수정 2816fe4(8a5ebbf 스냅샷 자체 검토)

| 문제 | 조치 | 테스트 |
|---|---|---|
| 1차: Folder Rules 980 pt 제목 "What It Would Do N…" | `AOMSectionTitle` 두 줄, 제목이 설명보다 먼저 자리를 받음 | `AOM736SkillTests` |
| 1차: Focus 빈 상태 3곳("No sessions yet", 첫 실행 문장, "No Focus activity yet.") | 띠의 "No sessions yet" 하나만, Activity는 기록이 생기면 | 1개 |
| 1차: Wi-Fi 스위치가 "None" | Wi-Fi 하드웨어가 있을 때만(`SystemToolRequirement.wifiHardware`), 대체 상태 "Unavailable" | 1개 |
| 1차: 장부 자리표시자, `scripts/__pycache__/` 미추적 | 커밋 전에 실제 수치로 채움, `.gitignore`에 추가 | — |
| 2차: 같은 980 pt에서 설명 "Would act on 1 of 1 it…" | 한 줄에 안 들어가면 설명이 제목 아래로 내려가 두 줄(`ViewThatFits`) | 2개(높이 측정 포함) |
| 2차: Wi-Fi 없는 CI에서 Network "Wi-Fi"(en0이면 무조건 Wi-Fi) | SystemConfiguration의 인터페이스 종류, Mac mini의 en0은 "Ethernet" | 1개 |
| 2차: 같은 선택 반복 — 구역 편집 4곳, Show Drop Shelf 2곳 | 지도 아래 디스플레이 옆 "Edit Snap Zones…" 하나, Files는 머리글 버튼만, "Zones: None on" 행은 구역이 있을 때만 | 2개 |
| 2차: 제목 형식 아닌 헤더 5개, 지도의 "None", "26 automations ran", "Fullscreen" | 제목 형식, "Empty", "26 automation runs", "Full Screen" | 3개 |
| 2차: Workspace 스냅샷이 "No automations yet"인데 실행 기록이 있음 | 표본 자동화를 Workspace에서도 채움(표본 데이터 실행만) | 1개 |

## 8. 하지 못한 것

- **실기기 확인 16개:** Remote Control 세션이라 컴퓨터 사용 요청이 "맥의 Claude 앱에서 한 번 설정 필요"로 돌아왔다. 맥에서
  볼 것: 런처 아래쪽 클릭 통과·그림자, 한글 조합 중 Return, Settings 견본의 투명도·대비 반영, 실제 Caches 검사와 Cancel.
- **가운뎃점:** 세 조각 이하(`AOMMeta`) 약 300곳은 규칙 안이라 두었다("Wait · 250 ms", "in 19 min · Work · Zoom").
- **동작 이름:** Automation의 "Capture Fullscreen", "Record Fullscreen"은 저장되는 rawValue라 두었다(표시 이름 층이 따로 필요).
