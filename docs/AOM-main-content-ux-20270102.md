# AOM 메인 창 콘텐츠 UX 개선 (2027-01-02)

기준: `0a4f76553be1161cd6767c3bad382dcb01bfde24` (9.20.0). 범위는 메인 창 Capture, Clipboard, Files, Recap(App Time 포함), Text Actions. 메모리·엔진·데이터 계산, 메뉴 막대 팝오버, 실제 선택 팝업, 릴리즈 노트 UI는 변경하지 않았다. 구현된 소스 기준이며 macOS 빌드/실화면/VoiceOver 검증은 이 작업에서 수행하지 않았다.

## 방향

- 기능 홍보형 카드 나열보다 **현재 일 + 다음 행동**을 먼저 보여준다. 각 도구의 주행동과 보조행동을 이름으로 구분한다.
- 목록과 설정을 같은 화면 위에 무한히 늘리지 않고 이름이 보이는 구역과 제목으로 분리한다. 선택했을 때만 해당 항목에 실행할 수 있는 행동이 나타난다.
- 모양이 편한 대신 숨겨진 기능은 검색·직접 진입·명시적 메뉴를 제공한다. 공간이 좁으면 글자가 사라지는 대신 줄바꿈/스택으로 재배치한다.
- 사용자가 이미 설정한 단축키, 검색·선택 작업, 이력·저장 설정, 옵션과 기존 작업 처리 함수는 유지한다. 범위 밖 UI와 백엔드는 손대지 않는다.

## 적용된 변경

| 페이지 | 기존 구조에서 발견한 불편 | 구현한 구조 |
|---|---|---|
| Capture | 여섯 개의 큰 행동 타일이 작업 공간보다 눈에 띔; 기록·라이브러리 저장 관계가 떨어져 있음 | Capture Area를 1차 행동으로, Text·Record를 항시 이름이 보이는 보조 행동으로 배치. Window/Full/Scrolling는 충분한 폭에서 직접, 좁은 폭에서 이름 붙은 모드 메뉴. Timer/More Tools 및 기록 제한 상태 유지. 라이브러리 선택·미리보기·저장 진입점, 미저장 수→선택, 보관 정책 안내를 한 흐름으로 정리. |
| Clipboard | 검색과 그리드/리스트, 상세 검사, 재사용 동작의 진입점이 흩어짐 | 안정된 동일 검색 입력을 반응형 레이아웃으로 유지. Open Shelf, Save History, Clipboard Tools, List/Gallery, Inspector, New Text·New Pinboard를 직접 구별. 선택한 항목 가까이 Copy, Stack, Pinboards, More Actions를 두고 기존 선택 검증 유지. 플로팅 Shelf 변경 없음. |
| Files | 최근 파일, 임시 보관, 네 개의 추천 타일, 긴 Tools 메뉴, Finder 설정, 활동의 목적이 섞임 | Workspace/File Tools/Finder & Setup/Activity를 명시적 바로가기 탭으로 분리. 모든 30개 FileToolsModel 케이스를 검색 가능한 작업별 목록(PDF, 압축·폴더, 미디어, 문서, 파일 정보)으로 표시. 한글 검색어 포함. 최근 파일/즐겨찾기 선택의 Compare·Convert Media는 경로를 명시한 Workspace 행동으로 유지하며, 일반 Tools에는 숨은 경로를 넘기지 않음. 기존 도구 시트·토스트·설정·활동/Undo 유지. |
| Recap | 도구 모드와 기간이 창 도구 막대에만 있으며 큰 요약 카드와 상세 통계·추천이 같은 위계 | Activity/App Time 및 기간을 본문 상단에 표시. Activity의 기간, 최근 차트와 누적 지표 차이, Focus와 건수 차이를 명시. 주간 차트 선택→Event Log·날짜/시간 필터 해제, 상세 통계·도구 탐색은 이름 붙인 접기. App Time 오늘/90일 구분, Pause 상태, Export Report와 기록 관리 구분. PNG 공유 포스터 형식/계산 그대로. |
| Text Actions | 실행 기능 수가 많지만 이름·기능 검색이 없고 미리보기 토글과 수동 호출 단축키가 숨겨짐 | 목록에 기능 검색·찾기(⌘F), 단일 결과 Enter·명확한 빈 상태. 필터 중 전역 순서 변경 방지, 지우면 기존 드래그/Option 화살표·Undo 복귀. 실제 상태 경고를 샘플보다 먼저, Sample Preview와 Shortcut을 본문에 노출. 고급 타이밍과 Copy 대체 읽기는 이름 붙은 접기. 실제 플로팅 팝업 변경 없음. |

## 참조 (디자인 원칙, 구현 복제 아님)

- Apple HIG [Layout](https://developer.apple.com/design/human-interface-guidelines/layout), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls), [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos). Apple의 Notes 도구 막대 예처럼 기능의 역할과 범위를 이름으로 구별하고, 선택·포커스·고급 옵션을 자연스러운 구역으로 나눴다.
- Samsung Design [One UI](https://design.samsung.com/global/contents/one-ui/)의 Focus Block과 사용자의 목표에 집중하는 계층, [One UI 7](https://design.samsung.com/global/contents/one-ui-7/)의 간결한 위계. 모바일 UI 형태 복제가 아니라 macOS의 목록, 도구 막대 및 키보드 조작에 적절한 원칙을 적용했다.
- 리포지토리의 이전 화면 자료 `docs/images/{capture,clipboard,files,activity}.png`, `docs/images/AOM-9.2-panel.jpg`와 릴리즈 노트 화면 소스를 비교했다. 이전 이미지들은 9.20 현재 실행 화면의 검증 증거가 아니다. 메뉴 팝오버/릴리즈 노트의 기존 밀도와 핵심 정보 중심 표현은 참고만 했다.

## 릴리즈 전에 실행할 수용 기준

1. 각 메인 화면 기본·최소 창 폭 및 낮은 창 높이, 라이트/다크, 대비 증가, 영문·긴 한글 이름에서 주행동/툴 이름과 핵심 상태가 잘리지 않는다. 시스템 기본 포커스 및 높은 대비에서 선택을 색상만으로 구별하지 않는지 확인한다. 실제 일반 텍스트 대비 4.5:1, 큰 텍스트 3:1 검증한다.
2. Capture 6개 기본 실행, Timer, More Tools, 화면 기록 제약, 단일·다중 선택, 저장·미저장·오류 흐름을 테스트 데이터로 확인. 라이브러리 필터와 저장 동작이 같은 항목을 대상으로 한다.
3. Clipboard 검색 중 창을 리사이즈하고 입력·포커스가 유지되는지, List/Gallery·Inspector·Copy·Stack·Pinboards·More Actions가 기존 선택만 가리키는지 확인. 실제 사용자 클립보드 아닌 샘플만 사용한다.
4. Files에서 30개 도구 검색·실행 경로를 합성 데이터로 확인. Selected Compare/Convert Media와 일반 File Tools 입력을 분리, 구역 전환 때 숨은 선택이 전달되지 않는지 확인. 다운로드·스크린샷 폴더, Quick Look, Finder 옵션, 활동 갱신·Undo·Retry 및 완료 시트·토스트 회귀 점검. 파일 변형/삭제는 격리 시험 파일로만 검증한다.
5. Recap의 기간·차트·로그·시간대 및 빈 상태, 필터·해제, 상세/추천 접기, PNG 저장; All Time의 누적 수와 제한된 보존 차트를 혼동하지 않는다. App Time의 off/paused/loading/empty 및 1일·7일·90일, CSV와 Erase All 확인창의 실제 범위를 검증한다.
6. Text Actions 기능 검색/빈 결과/Enter/⌘F, 선택 팝업 설정 미리보기, 검색 상태에서 재정렬 일시 제한, 지운 후 drag 및 Option–Up/Down의 실제 순서·Undo, Shortcut 설정 이동, 권한·일시정지 안내를 확인한다.
7. 모든 페이지 Tab, Shift-Tab, Enter, Space, Escape 및 VoiceOver 접근성 이름·값·상태가 맞고 포커스 이동 후 클릭이 의도한 행동을 실행한다. 사용자 설정/기존 기능 상태를 변경하지 않고 새 버전 마이그레이션을 확인한다.

정적 회귀 소스: `AllOfMacOSTests/AOMMainContentUX20270102Tests.swift` (캡처 모드 전체 매핑, Clipboard 반응형 경계, Files 도구 전체 매핑 및 검색, Recap 레이블/저장 값, Text Actions 의미 검색). 실제 테스트 실행이나 스크린샷 수치는 미확인이다. 새 UI 스냅샷으로 승인하고 릴리즈할 것.
