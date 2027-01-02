# AOM 메인 창 UX 재설계 · 실제 구현 및 인수 검증 명세

- 작성: 2027-01-02 / 독립 브랜치 `astra/aom-main-window-ux-20270102`.
- 기준: 원격 main `0a4f76553be1161cd6767c3bad382dcb01bfde24` (9.20.0, build 2027010202). Astra 6개 병렬 담당 작업을 이 기준에서 통합했다. 이전 백엔드/유틸리티 개발 브랜치, Duet의 변경, main은 수정·병합하지 않았다.
- **구현 범위**: 13개 메인 탭, Today/All Tools 두 작업공간, Settings/AI & Agents. 이전 점검에서 좋다고 판단한 메뉴 막대 팝오버와 릴리즈 노트 디자인을 보존했다. 이 문서는 저장된 소스 및 기존 역사적 화면 참고에 근거한다. 새로운 앱의 실제 렌더링·음성 읽기·하드웨어·컴파일·Swift XCTest 결과를 확인했다는 뜻이 아니다.

## 무엇이 문제였고 어떻게 방향을 잡았나

기존 창은 유틸리티의 범위는 큰데, 사용자가 어떤 페이지에서 무엇을 할 수 있는지 찾기 어렵고, 서로 다른 역할이 모두 비슷한 카드와 작은 설명으로 노출되는 문제가 있었다. 설정·검색·도구·최근 기록·실행 버튼이 한 화면에서 경쟁하고, 일부 주요 기능이 접힌 사이드바나 더보기, 작은 아이콘 뒤에 있었다. 문구나 모서리만 바꾸는 것보다 다음 다섯 가지를 구조적으로 바꿨다.

1. **탐색을 기본값으로**: Today / All Tools 고정, 각 도구의 이름과 작업 그룹이 기본 표시. 별도의 범위가 명확한 검색, 설정과 진단 직접 진입. 저장해 둔 즐겨찾기와 기존 단축키·탭 키는 그대로.
2. **작업공간의 위계**: 제목→현재 작업/선택→주행동→보조행동→현황/상세의 순서. 홍보형 타일·중복 지표를 줄이고 정렬된 행, 작업 탭, 목록+검사기, 사용자 의도가 분명한 동사형 버튼을 이용한다.
3. **상태와 행동을 엄격히 구분**: 실제 적용/설정됨/대상 없음/확인 불가, 최신/이전 보고/재설정 시각 경과, 미저장/기록/보관을 각각 명시한다. 실행과 비실행 검사도 이름으로 구별한다. 위험 범위와 권한·장치·저장 실패 등 중요 경고가 접힌 세부 영역에 묻히지 않게 한다.
4. **밀도 조절**: 탭과 Named Disclosure는 필요한 작업을 먼저 보게 하는 장치이지 기능을 삭제하는 장치가 아니다. 넓은 창에서는 목록/검사기, 좁은 창에서는 적응형 스택·줄바꿈·명시적 뒤로 가기. 장식보다 정보 전달과 행동을 우선한다.
5. **실행 안정성 보존**: 이 작업은 엔진 교체가 아니다. 기존 데이터/설정/권한·계정 서비스·보관 정책·실행·취소·Undo와 저장 ID를 유지한다. 화면 검색만으로 계정 교체나 위험 실행을 자동 호출하지 않는다.

## 13개 메인 탭별 구현 방향 및 인수 기준

| 화면 | 실제 구현한 구조 | 실제 macOS 인수 검증 |
|---|---|---|
| Today / All Tools | 상단 고정 탐색, 중요 경고·다음 행동 우선, 읽기 쉬운 계정 표·기록 상세 접기; 작업별 행과 12개 페이지 / 18개 유틸리티 범위, 도구/설정 검색 분리. 명시적 Show All/Compact, 저장된 개인화 유지. | 내장 모든 페이지에 중복 없는 도달, 창/검색/즐겨찾기에서 이전 선택 유지, 단일 안전 결과 Return, 위험 작업은 별도 시작. 권한 여러 개 누락 때 각각 행동 가능. |
| Capture | 영역 캡처 중심, Text/Record 항상 이름 표시, Window/Full/Scrolling 좁은 창 모드 선택, Timer·More Tools 유지. 미저장 수와 라이브러리 선택·저장·미리보기 관계 정리. | 캡처/영역/텍스트/녹화/타이머 진입 모두 확인, 권한 거부·미저장 여러 개·선택 취소·저장 오류, 보관 정보 노출. |
| Clipboard | Open Shelf, 검색·유형 필터/리스트·갤러리/Inspector, Save History/Hide Contents, 선택 미리보기 가까이에 Copy/Stack/Pinboards/More Actions. New Text/New Pinboard 직접 진입. | 같은 검색 입력과 선택이 리사이즈 후 유지, 0/다량 이력, 가림/잠금/만료, 키보드 조작 및 기존 실제 Shelf 보존. |
| Text Actions | 이름/기능 검색·⌘F, 단일 검색 결과 선택, 필터 중 전체 순서 변경 방지, 실제 상태 경고 먼저, Sample Preview와 Shortcut 이름 표시, 고급 타이밍 접기. | 키보드 찾기/선택/순서 변경·Undo, 필터 해제 복구, 샘플과 실제 실행 구별. 기존 플로팅 동작 메뉴 변화 없음. |
| Window Tiling | 창 목록/스냅존/전면 창/제스처·키·고급 작업 영역 직접. 이름 목록·선택·배치 우선, 데스크맵 선택적, Saved Windows/Scenes/Switcher 바로가기. | 1/2 모니터 및 같은 제목의 창 구별, 배치·취소·재시도, 기존 모든 배치·저장·제스처·스냅 설정. |
| Menu Bar 관리 | 10개 직접 작업 영역, Arrange Icons 목록 기본/Drag Layout 대안, 읽기 상태·선택·이동·검색 안내. 기존 팝오버 자체는 손대지 않음. | 부분 판독/읽는 중/정상 상태 구분, 드래그와 키보드 이동, 기존 설정/팝오버/아이콘 숨김 복구. |
| Files | Workspace/File Tools/Finder & Setup/Activity 탭; 검색 가능한 30개 파일 도구(한글 검색어 포함), 최근/즐겨찾기 선택에 명시적 Compare·Convert Media. | 모든 도구 도달 및 실제 선택 범위, 명시적 다른 작업 범위, 기존 파일 시트·작업 활동·Undo·폴더 선택. 샘플 폴더만 사용. |
| Automation | 대상 목록 및 전역 권한/중단 안내 상단; 선택 작업의 상태·Run Steps Now와 자동 스위치, Workflow / Runs & History / Options. 번호 붙은 단계, Check Shortcut은 실행 아님, 실행 결과/중단과 상세 타임라인. | 선택 변경/켜짐·정지/실행 중/실패, 비실행 검사를 실제 실행으로 오인하지 않음, 작업·단계·기록·고급 옵션 유지. |
| Folder Rules | 목록→검사기 또는 좁은 창 drill-in, Review All Enabled Rules·Automatic Watching, 편집/미리보기 모드, 현재 대상·검토 시각·이후 테스트/기록/템플릿. | 규칙 0/여러 개, 선택 vs 모든 규칙 범위, 오래된 결과/권한/오류, 기존 실행 확인 및 격리 샘플 폴더에서 원본·취소 검증. |
| Focus | Session/Timers/Break Reminders/Apps & Memory/Activity. 세션·라운드·휴식 총시간과 수동 다음 단계, 보호 상태, 앱/메모리 설정·측정, 별도 수동 종료 검토. | 1–8 라운드·끝 휴식·자동/수동 다음 단계, Pause/Resume, 대상 없음·스누즈, 앱 영역 밖 스캔 수요 관리, 기존 설정·기록 유지. |
| Audio | App Mixer/Devices & Settings 탭, 새 사용자 목록 기본(기존 저장 보기 존중), 실제 장치/적용·확인 불가·효과 설정 구분, 효과는 명시된 영역. | HomePod/외부 출력·내장 입력·끊김·권한·적용 불가, 저장 보기/프리셋 유지, 기존 믹서 효과/검색/측정 범위. 실제 오디오 장비 검증 필요. |
| System Tools | This Mac 기본 현황 + 실제 읽기와 경고, 즐겨찾기·빠른 조작·목적별 카테고리/full catalog, 하드웨어 charts/raw counters·SMC는 이름 붙인 상세. | 현재 상태/미확인/읽기 시각 명시, 카탈로그·검색·딥링크 도달, 위험 조작 기존 확인 유지, 센서/디스크 실제 장치 필요. |
| Recap / App Time | Activity/App Time, 기간 및 날짜 선택 표시. 수치/범위·경고 분리, 이벤트 로그 점프와 선택 해제, 상세/추천 접기. Export와 데이터관리 구분. | 정확한 기간/시간 기준, 빈·일시정지·일부 기록, 기존 공유 포스터와 기록 관리 동작 보존. |

### Settings와 Codex 계정 변경 진입점

**Settings → AI & Agents → Agents & Usage → Manage Accounts**. 현재 이 Mac의 Codex와 DSH를 별도 상태로, 추가 저장 계정을 별도 목록으로 구분했다. Add Account, Refresh Usage, 저장 계정의 Use in Codex 진입점을 명시적으로 만들었다. 기존 `ai#agentLimits` 및 `ai#agentLimitsNow` 딥링크·계정 변경 버튼이 그대로 대상이며 새로운 인증/자격증명 로직은 추가하지 않았다. “코덱스 계정 변경” 등으로 검색 시 관리 위치를 안내한다. 현재 값이 없거나 오래된 경우 실제 0%처럼 표시하지 않는다. 이 브랜치의 개선은 **계정 변경을 쉽게 찾는 UI**이며, 외부에서 바꾼 계정을 감지하는 별도 백엔드 구현의 통합 여부는 다른 브랜치로 검증해야 한다. Ask AI와 개인정보/백업/초기화는 각각 읽기 쉬운 이름과 드러나는 작업으로 정리했다.

## 잘 된 기존 디자인 보존 증거

- 메뉴 막대 팝오버의 핵심 파일 `AOMMenuBarPanel.swift` (`289e6c8413f14e86089f774e85cba0c9f44ce510`), `AOMPanelPage.swift` (`3f69078f82893a732cab865eb1eb0dc60a567e9b`), `AOMAgentUsageCard.swift` (`70b55f833e9af23f7aa7aaebe61859cfeb3683ba`) 변경 없음. 핵심 팝오버의 짧은 Now/System/Tools 전환 및 실시간 중요한 항목 우선 배치를 메인 창에 적합한 구조로 응용했다.
- 릴리즈 노트 `WhatsNewPanel.swift` (`8e74d886910121683ac657662f3fa428646c1796`) 변경 없음. 잘 읽히는 버전별 제목/항목의 위계, 짧은 의미 중심 문장을 참고했다.
- 서비스 파일에서 바뀐 것은 `AOMMenuShelf.swift`, `MenuBarHider.swift`, `MenuBarHotkeys.swift`의 기존 안내 경로 문구 3개뿐이다. 새 Arrange Icons / Hiding and Reveal에 맞추었다. 메뉴 관리 도구의 탐색 구조를 바꿨지만 숨김·보존 로직은 교체하지 않았다. 기존 Data/AI backend, SwiftPM 빌드/릴리즈 경로, 인증 서비스 변경 없음.

## 디자인 레퍼런스와 근거 한계

**Apple macOS HIG (공식)**: [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos), [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [Layout](https://developer.apple.com/design/human-interface-guidelines/layout), [Settings](https://developer.apple.com/design/human-interface-guidelines/settings), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls). Notes의 공식 도구 막대 예시와 macOS Settings의 선택/검색 방식을 참고: 자주 쓰는 행동을 창 전체와 선택 대상의 문맥에 맞춰 배치하고, 익숙한 네이티브 목록 및 검사기 패턴에 맞춘다.

**Samsung One UI (공식)**: [Basic layout](https://developer.samsung.com/one-ui/layout/basic.html), [Focused and purposeful](https://developer.samsung.com/one-ui/writing/focused-and-purposeful.html), [Lists](https://developer.samsung.com/one-ui/comp/list.html), [Visual depth](https://developer.samsung.com/one-ui/structure/visual-depth.html), [Interaction and control](https://developer.samsung.com/one-ui/accessibility/interaction-and-control.html), [One UI 7 design](https://design.samsung.com/global/contents/one-ui-7/). 관찰/조작 영역 구분, 제목 및 문구의 목적, 중요 상태 우선, 단순한 깊이와 일관된 목록을 적용. 모바일의 거대한 제목·조작 위치나 브랜드 외형을 그대로 복제하지 않았다. macOS의 포인터와 키보드 작업 특성을 유지했다.

역사적 저장 화면 `docs/images/board/workspace-after-light.webp`은 실제 이전 시점의 리포지토리 시각 자료로 구조를 확인하는 데 활용했지만 9.20.0의 현 설치/현재 사용자의 실제 화면이나 새 코드의 최신 렌더링으로 혼동해서는 안 된다. 새 화면 사진은 실제 macOS CI 산출물로 검증할 예정이다.

## 공통 인수 검증 · 다음 단계

- 소스 정적 검증: 기존 도구/세부 설정 ID, 저장 raw 값 및 딥링크 유지, 기존 팝오버/노트 해시 비교, 변경분 공백/정적 접근성 가드. 새로운·갱신된 XCTest 소스는 도구/검색 범위와 키보드 탐색, 중요 경고, 기존 기능 경로, 기간/카테고리, 계정 scope, 상태 표현의 회귀를 검사하도록 작성했다. 실제 Swift 컴파일 및 XCTest 실행 결과를 아직 확보하지 않았다.
- 렌더링 검증: 기존 `tests.yml`의 비릴리즈 `workflow_dispatch`(`package=false`)로 먼저 macOS 컴파일, 실제 테스트 확인. 성공 후 아래 기존 UI snapshot CI를 정확한 새 브랜치에 수동 실행한다. `astra/**` 이름은 UI 자동 push 트리거에 포함되지 않는다. 배포/서명/릴리즈/설치 작업을 실행하지 않는다.

```sh
gh workflow run ui-snapshots.yml --ref astra/aom-main-window-ux-20270102 \
  -f scope=full -f sizes='980x652 1320x860' \
  -f extras='settings menubarpanel automation-inspector folderrules-inspector files-inspector workspace-tools sidebar-workspace sidebar-last'
```

- 위는 13 탭 × 2 창 크기 × 2 테마 및 8 보조 프리뷰 × 2 테마 = 계획 68회 시작이다. 실제 PNG·JSON 관측값·window capture artifact를 확인하기 전 68회 성공이라고 보고하지 않는다. All Tools의 전체 scroll content 한 화면 강제 대신 제목, 가시적 실제 입력/첫 행동, 12개 페이지 및 18개 유틸리티 구조를 검증하며 기존 화면 크기/선택·가시성·테마 검사 유지. Today의 하단 캡처 fixture는 테스트용 인수에서만 timeline을 펼친다. 설정은 별도 680×480 및 큰 크기, 계정 이름 길이/0·2+ 계정 등 실제 사용자 값 아닌 구성으로 추가 확인한다.
- 라이트/다크에서 헤더와 실제 주행동이 보이는지, 반복되는 카드·불필요한 빈 공간·줄잘림/겹침·탭 선택 일치, 닫기·뒤로·검색/Return·Tab·Escape/VoiceOver 접근, 강화 대비·투명도 줄이기·큰 글자 및 영/한글 긴 이름을 확인한다. 최소창에서 전체 목록이 보이도록 억지 축소하지 말고, 선택 항목은 스크롤 후 보이며 모든 도구를 접근할 수 있어야 한다.
- 실제 데이터 작업은 사전 승인 없는 실행 대신 격리 fixture로 정상/취소/실패/권한 거부/장치 제거를 시험, 기존 settings/shortcut/data 유지. 자동 작업 실행, 계정 로그인 및 실제 기기 검사는 사용자의 데이터/계정을 자동 변경하여 검증하지 않는다.
- 시각/실사용 완성도는 다음 실제 CI와 사람이 화면을 확인한 뒤 판단하고, 확인되지 않은 기능 결함이나 성능 수치를 단정하지 않는다.

세부 근거·회귀 기준: `AOM-main-content-ux-20270102.md`, `aom-window-menu-management-ux-20270102.md`, `AOM-main-window-audio-system-UX-20270102.md`, `ux-settings-agents-20270102.md`.
