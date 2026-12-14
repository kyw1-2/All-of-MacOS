# 7.65: 감축 보고서 §5의 일곱 항목, 디자인 키트 한 벌, 바이너리에서 직접 센 UI API

기준은 7.64.0(fcb54a18)이다. 숫자는 모두 CI 실행이나 저장소에서 잰 값이다.

## 1. 범위

- "AOM 코드 절반 감축 리팩토링 보고서" §5에서 고른 일곱 항목: #4 오디오 진단, #5 BetterTouchTool 프리셋 가져오기, #6 상단 캡처 선반, #7 회의 녹음, #9 온보딩·What's New·안내·기능 목록, #10 비교 도구 셋, #11 수동 진단 워크플로. 고르지 않은 #1·#2·#3·#8은 그대로다.
- UI/UX: 디자인 키트를 한 벌로 줄였다(섹션 API, 기본 버튼 표기, 글꼴 토큰). Oracle의 Ghidra 의사 코드에서 공개 UI API 이름을 직접 세어 고른 세 가지(글래스 묶음, 짝 버튼 묶음, 검색 필드와 검색 빈 화면)를 넣고, ZIP 창을 도구 창 틀로 옮겼다.

디컴파일 자료에서 옮긴 것은 없다. 함수의 의사 C 코드에 공개 API 이름이 나오는 함수 수를 앱마다 셌을 뿐이고, 코드·상수·문자열·아이콘은 보지도 옮기지도 않았다. GPL 앱(Ice, Thaw, AltTab)은 세지 않았다.

## 2. 감축 보고서 §5

| 항목 | 한 일 | 제품 물리줄 | 테스트 물리줄 |
|---|---|---:|---:|
| #7 회의 녹음 | 녹음기와 그 부속(MeetingRecorder, MeetingExtras)을 지웠다. 회의 알림은 남는다. 저장된 자동화에 지워진 동작이 있으면 실행 때 "“…” is no longer in All of MacOS" HUD가 뜬다(`TriggerAction` 디코더). 받아쓰기 권한 요청은 `DictationController.speechAuthorization()`으로 옮겼다 | −1,052 | −51 |
| #5 BTT 프리셋 가져오기 | 가져오기, 보고서 화면, 대응표 세 파일을 지웠다. 프리셋 가져오기는 AOM의 JSON만 연다 | −2,083 | −9 |
| #11 수동 진단 워크플로 | `perf-bench.yml`, `release-timing.yml`, 측정 스크립트 셋, 페이지 전환 측정(`AOMPageSwitchBench`)을 지웠다 | −186 (워크플로·스크립트 −1,071) | 0 |
| #4 오디오 진단 | 끊김 표시·조언·사건 기록, `audio-health.json`, 조작 시간 기록(a33ed4d9)과 이벤트 로그 폴러·사건 원장·경로 사실 공개(27f03a18)를 제품에서 뺐다. 끊김 문맥(`AudioGapContext`)은 재생 복구가 쓰므로 남겼다 | −1,505 | −490 |
| #6 상단 캡처 선반 | `MediaHistoryOverlay`를 지웠다. Capture History 명령은 Capture 페이지의 갤러리를 연다 | −987 | 0 |
| #10 비교 도구 셋 | 파일·폴더·PDF를 위쪽 세그먼트로 고르는 Compare 창 하나(`CompareView`). 파일 쪽에서 PDF 둘을 고르면 같은 창이 PDF로 넘어간다. 폴더·PDF 비교도 도구 창 틀(`AOMToolScaffold`)을 쓴다 | +36 | 0 |
| #9 카탈로그 하나 | Welcome·What's New·Setup Guide·기능 목록이 같은 행(`AOMCatalogRow`)과 권한 행(`AOMPermissionRow`)을 쓴다. Setup Guide는 따로 된 창이 아니라 Workspace 도구 목록의 범위(All Tools, 그룹들, Setup Guide)이고, 사이드바의 ?가 그 범위를 연다. 메뉴 막대 설정 안내는 한 페이지다. What's New는 7.55부터만 싣는다 | −327 | −1 |
| 합계 | | −6,104 | −551 |

테스트는 지운 기능을 검사하던 것만 같이 지웠고, 새로 더하지 않았다. What's New를 7.55부터로 줄이면서 두 파일의 버전 쌍을 옮기고, 목록에서 빠진 항목을 찾던 단언 하나를 뺐다.

## 3. 디자인 키트 한 벌

| 무엇 | 전 | 후 |
|---|---|---|
| 섹션 | `AOMSectionCard`(3.x) 12곳과 `AOMSection` | `AOMSection` 하나. `fillsHeight`를 받는다. 옛 API의 `symbol`·`tint`는 받기만 하고 그린 적이 없었다 |
| 기본 버튼 | `.buttonStyle(AOMPrimaryButtonStyle())` 63곳, `.aomPrimaryButton()` 20곳 | `.aomPrimaryButton()` 83곳 |
| 글꼴 | 원시 텍스트 스타일 144곳(`.font(.callout)`, `.aomText(.subheadline, …)` 등, 메뉴 막대·런처 화면에 몰림) | 모두 `AOMFont` 토큰. 값이 같은 토큰을 골랐고(예: Subheadline → `AOMFont.caption`), 무게만 다르면 토큰에 `.weight`를 붙였다 |
| 10 pt 글 | 값 표시, 그림 크기 줄, 좁은 클립 줄, 세계 시계의 도시 이름이 10 pt | 11 pt(`AOMFont.caption`). DESIGN.md "문장은 11 pt 아래로 내려가지 않는다". 배지·기호·숫자 눈금은 10 pt(`AOMFont.badge`) 그대로 |
| Extract from ZIP | 혼자 만든 폼: 머리말, 둥근 텍스트 필드, 표, 빈 결과는 회색 글 | 도구 창 틀: 막대에 검색 필드(`NSSearchField`, ⌘F, Esc로 지움)·Pick Shown·Clear·Keep Folders·Extract To…, 초점 줄에 보관 파일 이름과 요약, 표는 "Files" 카드 안, 진행과 결과는 상태 줄. 맞는 파일이 없으면 `ContentUnavailableView.search`, 폴더만 있으면 빈 상태 |

## 4. Ghidra 의사 코드에서 직접 센 UI API

자료: Oracle `aom40-1214/full/<번호>/*.tsv.gz`. 앱마다 대표 Mach-O의 함수별 의사 C 코드(base64)다. GPL인 Ice·Thaw·AltTab을 빼고, 배포본이 없는 Dropover를 뺀 37개 앱, 558,609개 함수를 읽기 전용으로 훑었다. Swift 기호는 맹글링된 이름에 나오는 형태(예: `GlassEffectContainer`, `10AppIntents`)로 셌다. 오른쪽 AOM 숫자는 7.64.0의 `git grep` 줄 수다. `full/SIGNALS.md`가 적듯 0은 쓰지 않는다는 증거가 아니다(동적 디스패치, 기호 제거).

| 공개 API | 쓰는 앱(함수 수) | AOM 7.64 | 7.65 |
|---|---|---|---|
| `GlassEffectContainer` | PastePal 9, Capso 4, Homerow 4, menew 3 | 0 | `AOMGlassRow`가 떠 있는 창의 글래스 버튼을 한 컨테이너에 둔다. Text Capture HUD의 넷, 매크로 녹화 막대의 둘. 간격 0이라 쉴 때는 떨어져 있다 |
| `glassEffect` / `NSGlassEffectView` | 6개 앱 51 / 6개 앱 32 | `glassEffect` 3 | 그대로. AOM은 SwiftUI 수정자로 쓴다 |
| `ControlGroup` | ForkLift 136, Pure Paste 2 | 0 | 앞뒤 한 쌍을 하나로: Insights의 기간 이동, PDF 비교의 쪽 위아래 |
| `ContentUnavailableView` | PastePal 4 | 12 | ZIP의 검색 결과 없음 |
| `NSSearchField` | 8개 앱 47(PastePal 10, SaneBar·MonitorControl·Capso·TextSniper·Pure Paste 각 6) | 6 | ZIP 창 검색이 같은 필드(`AOMToolbarSearchField`) |
| `cancelOperation` | 10개 앱 43(ForkLift 16, Yoink 8, Lunar 4, PastePal 4) | 재정의 2, 필드 위임 1, `onExitCommand` 22, 키 코드 53 검사 32 | 그대로. 텍스트 필드가 있는 떠 있는 패널에서 Esc는 먼저 필드 편집기로 가고, 키 창이 되지 않는 오버레이에는 응답자 사슬이 닿지 않는다. 로컬 모니터가 이 둘을 위해 있다 |
| App Intents | 7개 앱 2,615(Lunar 946, Crisp 928, menew 456, PastePal 135) | 0 | 못 했다. SwiftPM 빌드는 App Intents 메타데이터를 만들지 않는다(Xcode 빌드 단계가 한다). 남은 일 |
| `NSToolbar`, `NSSegmentedControl`, `NSPopover` | 16개 앱 364, 9개 앱 88, 15개 앱 77 | SwiftUI `.toolbar`, 세그먼트 `Picker`, `.popover` | 그대로. AppKit 앱이 직접 만드는 같은 컨트롤이다 |
| `QLPreviewPanel` | 5개 앱 48(ForkLift 18, Marta 11, Capso 7) | `.quickLookPreview` 3, `QLPreviewView` 1 | 그대로. Capture 갤러리의 Space는 AOM의 큰 보기다 |
| `LabeledContent`, 묶음 `Form` | 6개 앱 62, 3개 앱 71 | 11, 5 | 그대로. 설정 행은 `AOMSettingRow` 하나다(DESIGN.md) |
| `fileImporter`, `NSMenuItemBadge` | PastePal 4, SwiftBar 3 | 0, 0 | 그대로. 파일 선택은 7.64의 `AOMFilePicker` |
| TipKit, `inspector`, `PhaseAnimator`, `sensoryFeedback`, `containerBackground` | 없음 | — | 37개 앱 어디에도 나오지 않아 가져올 근거가 없다 |

정리하면, 이 앱들이 쓰는 UI API 대부분을 AOM은 SwiftUI 쪽 이름으로 이미 쓰고 있었다. 빠져 있던 것은 글래스 버튼 묶음과 앞뒤 버튼 묶음이고, 검색 빈 화면과 검색 필드는 ZIP 창 하나에만 빠져 있었다.

## 5. 줄 수

| | 7.64.0 | 7.65.0 | 차이 |
|---|---:|---:|---:|
| 제품 파일 | 849 | 840 | −9 |
| 제품 물리줄 | 232,841 | 226,732 | −6,109 |
| 제품 SLOC | 187,792 | 182,639 | −5,153 |
| 테스트 물리줄 | 20,272 | 19,721 | −551 |

§5 일곱 항목 −6,104, 디자인 키트와 UI −16, 버전과 What's New +11. 워크플로·스크립트(Swift 밖) −1,071.

## 6. 검증

- 테스트: 1,215개 실행, 17개 건너뜀, 실패 0, 13.7초(run 49408468530, 6690d414). 7.64의 1,244개보다 29개 적은 것은 지운 기능의 테스트다.
- UI 스냅숏(두 모양, 전체 행렬): 라이트·다크 모두 첫 시도에 통과(run 49408550222, 6690d414). Compare 창의 세그먼트와 "Lines" 카드, Insights의 앞뒤 한 쌍, Archives 창의 "Contents" 카드를 사진으로 확인했다. Extract from ZIP은 행렬에 없어(`zip:` 미리보기는 이름으로만 연다) 사진이 없다.

## 7. 남은 일

- 감축 보고서 §5 #1·#2·#3·#8: 고르지 않았다.
- 설정의 "구역 초기화"(통합 명세 §5.6): 설정 항목(`SettingItem`)이 저장 키를 모르므로 구역마다 무엇을 지울지 정할 수 없다. 키 선언부터 필요하다.
- App Intents: Xcode 빌드 단계가 필요하다.
- Esc 경로: 위 4절의 이유로 로컬 모니터를 남겼다.
- Ghidra 보고서 #1(2FA 암호화 내보내기)은 사용자의 결정을 기다린다.

## 8. 7.65.1: 최종 검수가 남긴 다섯 문제

7.65.0 최종 검수(조건부 통과)가 고칠 것으로 남긴 다섯 가지다.

| 문제 | 원인 | 7.65.1 |
|---|---|---|
| 디스플레이를 연달아 바꾸면 이전 설정으로 못 돌아갈 수 있다 | 대기 중인 변경을 하나만 들고 있어서, 15초 안에 다른 디스플레이를 바꾸면 앞 디스플레이의 변경이 묻지 않고 확정됐다. 바꾼 뒤 모드를 다시 읽지 못하면 "그대로"로 보고 되돌릴 길을 버렸다 | 디스플레이마다 대기 변경을 하나씩 든다. 카드 하나가 모두를 묻고("Keep These Display Settings?"), Revert나 카운트다운이 모두를 처음 모드로 돌린다. 다시 읽지 못한 모드는 바뀐 것으로 본다 |
| 캡처 기록 단축키가 메인 창을 강제로 띄운다 | 7.65의 #6에서 ⇧⌘6이 메인 창의 Capture 페이지를 열면서 메인 창을 앞으로 가져오고 페이지를 바꿨다 | 캡처 갤러리를 별도 창("Capture History")으로 연다. 메인 창은 페이지도, 닫힌 상태도 그대로다. 그 창이 앞에 있을 때 ⇧⌘6을 다시 누르면 닫히고 직전 앱으로 돌아간다 |
| ZIP: 검색 뒤 선택 해제, 검색창 포커스 | Clear가 검색에 보이는 행만 풀어 숨은 선택이 남았는데 버튼은 켜져 있었다. 압축을 읽는 동안 검색창이 꺼져 있어 창이 열릴 때의 포커스 요청이 버려졌고, ⌘F 연결도 없었다 | Clear는 모든 선택을 푼다. 개수 줄에 검색에 가려진 선택 수를 적는다. 읽는 동안에도 검색창을 켜 둔다. ⌘F(Edit › Find…)가 검색창으로 간다 |
| 지운 기능이 든 옛 프리셋 | 프리셋 파일은 7.65부터 지운 동작을 이름이 적힌 HUD로 읽었지만, 파일을 못 읽을 때 쓰는 복구본(Core Data 저장소)은 동작 종류를 `ActionType`으로 바로 바꿔서 지운 동작 하나에 전체가 실패했다 | 복구본도 같은 디코더를 거친다. 가져오기는 그런 동작이 몇 개인지 알린다 |
| 개발용 오디오 진단이 없어졌다 | 감축 보고서 #4는 "개발용으로만"이었는데 7.65는 읽는 길까지 지웠다(기록은 메모리에 남아 있었다) | 상태 메뉴 More의 App Audio Mixer…에서 ⌥를 누르면 Save Audio Event Log가 된다. 최근 이벤트 200개와 카운터를 `Application Support/AllOfMacOS/Diagnostics/audio-events-<시각>.json`(0600)에 쓰고 Finder로 보여 준다. 새로 기록하는 것은 없다 |

줄 수: 제품 물리줄 226,732 → 226,852(+120: 다섯 문제 +113, 버전과 What's New +7), SLOC 182,639 → 182,724, 파일 840 그대로. 테스트 19,721 그대로.

검수 ZIP에 든 추가 감축 패치 두 안(233줄, 260줄)은 적용하지 않았다. 내려받기 폴더는 읽지 않는다는 원칙 때문에 패치를 보지 못했다.
