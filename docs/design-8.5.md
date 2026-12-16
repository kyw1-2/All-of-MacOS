# AOM 8.5 — 런처를 Raycast와 비교 점검

8.5는 AOM 런처(⌘K)를 Raycast의 기본 기능과 하나씩 비교한 결과입니다. 이미 있는 기능은 표에 적어 두었고, 빠진 기능은 AOM의 기존 기능에 연결해서 넣었습니다. 사용자가 짚은 문제 "엔터를 두 번 눌러야 실행된다"를 가장 먼저 고쳤습니다.

## 1. "엔터엔터" 원인과 수정

- **원인:** 7.36 §15 규칙입니다. 입력 중인 글자(marked text)가 있으면 Return은 확정만 하고 행은 실행하지 않았습니다. 한글은 마지막 음절이 늘 조합 중이라서, 한글로 검색하면 Return을 반드시 두 번 눌러야 했습니다.
- **수정:** 조합 중인 글자가 한글이면 입력기가 먼저 확정하게 둡니다. 화면이 새 검색어를 반영한 뒤(30 ms 간격으로 최대 4번 확인) 같은 Return으로 다음 중 하나를 실행합니다.
  - 선택된 행
  - ⌘K 패널에서 강조된 동작
  - AI 질문
- **예외:**
  - 일본어와 중국어는 Return이 변환 후보를 고르는 키라서 예전처럼 확정만 합니다.
  - 위험한 동작(Force Quit, Uninstall, Delete)은 따로 한 번 더 누른 Return에서만 실행됩니다. CI의 Kill Process 재생 검사도 이 규칙에 맞춰 통과해야 합니다.
- **코드:**
  - `AllOfMacOS/Views/AOMComposition.swift`
  - `QuickCommandPalette+Presentation.swift`의 Return 처리
  - `QuickCommandPalette+Workbench.swift`의 `returnAfterComposition()`

## 2. Raycast 기능 대조

| Raycast | AOM 8.4까지 | 8.5 |
|---|---|---|
| 앱 실행, 파일 검색, 메뉴 항목 검색 | 있음 (Applications, Files, Menu items) | — |
| 클립보드 기록 (Enter = 붙여넣기) | 있음 | — |
| 스니펫과 키워드 자동 확장 | 있음 (Typed Strings, 스니펫 화면) | — |
| Quicklinks와 인라인 검색어 ("g swift") | 있음 | — |
| 스크립트 명령의 인라인 인자 | 인자 화면으로 이동 (Return 2번) | **"이름 인자"로 바로 실행 (Return 1번)** |
| 즐겨찾기 (⌘⇧F) | 없음 (폴더 즐겨찾기만) | **추가** |
| 계산기: 단위, 진법, 퍼센트 | 있음 | — |
| 계산기: 시간대 | 없음 | **추가** |
| 계산기: 날짜와 D-day | 없음 | **추가** |
| 계산기: 환율 | 없음 | **추가 (ECB 일일 기준 환율)** |
| Focus (방해 앱 차단 세션) | 7.58에서 세션 타이머를 정리함 | **Focus 모듈에 다시 연결** |
| Floating Notes | Scratchpad | — |
| AI (Quick AI, Chat, 명령) | 있음 (Tab = 초안, Return = 전송, 7.53.2) | — |
| 별칭, 단축키, Fallback, Pop to Root 90초 | 있음 | — |
| 이모지, 기호, 시스템 명령, 창 관리, 일정 | 있음 | — |
| 입력 소스 자동 전환 | 있음 (런처를 열면 영어로) | — |

## 3. Ghidra 근거 (aom40-1214, 37개 앱, GPL 제외)

함수 가운데 해당 API 이름이 나오는 개수만 세었습니다. 코드와 문자열은 옮기지 않았습니다. Raycast는 이 데이터셋에 없어서, 같은 종류의 런처와 유틸리티로 판단했습니다.

- **`hasMarkedText`:** Capso만 2개이고 `markedRange`와 `unmarkText`는 0개입니다. 조합 중인 글자를 직접 다루는 앱이 드물어, 대부분 입력기 기본 동작(확정 후 실행)을 그대로 따릅니다.
- **`TISSelectInputSource`:** Homerow 5개입니다. 입력 소스를 바꿨다가 Esc로 되돌립니다. AOM은 이미 런처를 열 때 영어로 바꿉니다.
- **`NSWorkspaceDidActivateApplicationNotification`:** AeroSpace, SaneBar, PastePal, menew가 씁니다. 앱이 앞으로 오는 순간을 보고 반응하는 방식이라 Focus 세션도 같은 방식을 씁니다.
- **`timeZoneWithName` / `timeZoneWithAbbreviation`:** Hammerspoon, Shortcat, Lunar, PastePal이 씁니다. 시간대는 이름과 약어로 찾습니다.
- **`NSDataDetector`:** PastePal 6, menew 4, Pure Paste 4, TextSniper 3입니다. 날짜 문장은 데이터 감지기로 읽습니다. 숫자와 한글 날짜는 직접 읽습니다.
- **`activateWithOptions`:** menew 12입니다. 명령 팔레트가 결과를 실행할 때 앱을 앞으로 가져옵니다.
- **menew Palette:** 실행 클로저를 검색 색인과 따로 둡니다. AOM의 PaletteAction과 같은 구조라 즐겨찾기도 행 ID만 저장합니다.

## 4. 바뀐 것

- **한글 Return 한 번:** §1에 적은 대로입니다.
- **즐겨찾기:** `LauncherFavorites`가 행 ID를 저장합니다(`AOMLauncherFavorites.v1`).
  - 빈 런처에서 Favorites가 Suggestions 위에 옵니다.
  - ⌘⇧F 또는 ⌘K 패널에서 넣고 뺍니다. ⌘K 패널에서 위아래로 순서를 바꿉니다.
  - 실행 중이 아닌 앱과 스니펫, 스크립트도 즐겨찾기에 보입니다.
- **세계 시간, 날짜, 환율:** `AOMCore/Services/Palette/AOMWorldAnswers.swift`(입력을 읽는 부분만 담은 순수 코드)와 `PaletteCurrencyRates`(받아서 12시간 캐시)가 맡습니다.
  - 결과는 계산기 행 모양으로 결과 위에 고정됩니다. Return은 답을 복사합니다.
  - 환율은 ECB의 공개 파일만 요청합니다. 검색어는 Mac 밖으로 나가지 않습니다.
- **Focus 세션:** `FocusSession`이 맡습니다. 메신저, SNS, 영상, 음악, 게임 앱을 숨기고 종료하지는 않습니다.
  - 시작할 때 이미 열린 앱을 숨기고, 세션 중 앞으로 오는 앱도 바로 숨긴 뒤 남은 시간을 HUD로 알립니다.
  - "focus 50m"과 "집중 1시간"은 Keep Awake와 같은 시간 문법을 씁니다.
  - Focus 모듈이 꺼져 있으면 행이 사라지고, 검색하면 "Turn On Focus"가 나옵니다.
- **스크립트 인라인 인자:** "스크립트 이름(또는 별칭) 인자"를 입력하면 결과 위에 고정 행이 생깁니다. 신뢰 확인은 예전과 같습니다.

## 5. 하지 않은 것

- **웹사이트 차단:** 브라우저 주소를 읽으려면 자동화 권한이 필요해서, 앱 차단만 넣었습니다.
- **확장 스토어, 팀 공유, 클라우드 동기화:** AOM의 로컬 우선 원칙과 맞지 않습니다.
- **AI Tab 동작:** 7.53.2의 결정(Tab = 초안, Return = 전송)을 그대로 둡니다.
