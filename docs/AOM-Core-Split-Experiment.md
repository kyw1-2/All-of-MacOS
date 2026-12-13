# AOMCore 분리 실험: Files·Folder Rules 서비스

브랜치 `exp-core-files-rules`, 기준 3b346428(7.54 main). 실험이며 릴리스가 아니다. 버전은 그대로다.

질문: 잘 바뀌지 않는 서비스를 앱 타깃에서 AOMCore로 옮기면 UI만 바꾼 뒤의 빌드가 짧아지는가.
7.38에서 33,400줄을 옮겼을 때 릴리스 빌드 시간은 그대로였다(docs/design-7.38.md §6, 두 순서의 기하 평균 1.00).
그래서 줄 수가 아니라 증분 빌드에서 AOMCore가 다시 쓰이는지를 잰다.

## 1. 옮긴 것

5a822185. 서비스 파일 21개, 6,999줄(옮긴 뒤, `public`과 생성자 포함)을 `AllOfMacOS/Services/`에서 `AOMCore/Services/`로 옮겼다.

| 폴더 | 파일 |
|---|---|
| Files (13) | DMGQuickInstaller, FilesActivityLog, FilesDialogHelper, FilesDialogTracker, FilesDualPane, FilesFolderLists, FilesPaths, FilesRecentFiles, FilesSettings, FilesShake, FilesShelf, FolderCompare, Remote/RemoteFiles |
| FolderRules (8) | FolderRulesDiskImageInstaller, FolderRulesEngine, FolderRulesExecutor, FolderRulesImageOptimizer, FolderRulesLive, FolderRulesRunner, FolderRulesStore, FolderRulesTemplates |

- 앱에 남긴 것: `FilesModule.swift`, `FolderRulesModule.swift`. 앱 델리게이트, 상태 메뉴, 패널, 모듈 스위치를 부르는 접착 코드다.
  SwiftUI 뷰는 하나도 옮기지 않았다.
- 모듈 크기(Swift 줄):

  | | 기준 3b346428 | 분리 후 5a822185 |
  |---|---|---|
  | 앱(AllOfMacOS) | 578개 파일, 202,145줄 | 558개, 195,193줄(−3.4%) |
  | AOMCore | 272개, 34,025줄 | 296개, 41,245줄 |
  | 합 | 236,170줄 | 236,438줄(+268) |

- 공개 범위: 앱이 이름으로 부르는 선언과 모든 타입·생성자에 `public`을 붙였다(750곳). 앱이 부르지 않는 멤버 약 130개는 internal로 남겼다.
  앱이 암묵 생성자를 부르던 구조체 8개에 명시 `public init`을 두었다(FilesRecentFile, FilesTransfer, FilesTransfer.Move,
  FilesTransfer.Failure, FolderCompare.Side, RemoteConnection, FolderRulePreviewItem, FolderRulePreview).
- 테스트: 옮긴 타입의 internal 멤버를 쓰는 테스트 6개에 `@testable import AOMCore`를 더했다.
  소스를 읽는 테스트 2개(AOM7537Tests, FilesTransferHistoryTests)는 FilesDualPane.swift의 새 경로를 읽는다.

## 2. 끊은 역참조

옮긴 파일이 앱에만 있는 코드를 부르던 곳이다. 세 가지로 끊었다. 동작은 그대로다.

### 2.1 순수한 것은 AOMCore로 내렸다

| 전 | 후 |
|---|---|
| `PresetManager.isUIPreview`, `.previewDirectory` | `AOMUIPreview.isActive`, `.directory`(AOMApp.swift). PresetManager는 이것을 넘겨준다 |
| `PresetManager.isRunningTests` | `AOMSupportDirectory.isRunningTests`(PresetManager가 원래 이것을 넘겨주던 값) |
| `SyntheticInput.selfTag`, `ActionExecutor.textEvents` | `AOMSyntheticKeys.selfTag`, `.textEvents`. 앱의 둘은 이것을 넘겨준다 |
| `AOMCheckedFile`, `FocusStorage.Loaded`, `FocusDataProblem`(FocusStorage.swift) | AOMCheckedFile.swift. `FocusStorage.Loaded`는 `AOMCheckedFile.Loaded`의 별칭이다 |

### 2.2 앱이 넣는 클로저: `AOMAppHooks`

AOMCore에 `AOMAppHooks`를 두고, 앱이 `AOMLauncher.main()`의 첫 줄에서 채운다(`AOMAppHooks+Install.swift`).
`swift test`에서는 `main()`이 돌지 않으므로 기본값(멈춤 아님, 패널 없음, HUD 없음 등)이 쓰인다. 전에도 테스트는 이 경로를 조용히 지났다.

| 훅 | 옮긴 파일이 전에 부르던 것 |
|---|---|
| `automationIsOn` | `AutomationGate.isOn && !TriggerSuppression.shared.isPaused`(FolderRulesEngine, FolderRulesLive) |
| `automationAllows(_:)` | `AutomationGate.allows(.system / .mouse)`(FilesDialogHelper, FilesShake). 입력 종류는 AOMCore의 `Input`으로 받아 앱이 `TriggerSuppressionKind`로 바꾼다 |
| `isPausedForApp(_:)` | `TriggerSuppression.shared.isPaused(forApp:)` |
| `pauseChanges` | `TriggerSuppression.shared.$pause` |
| `observeMasterSwitch` | `AutomationGate.observe(change:)` |
| `makeDialogPanel` | `FilesDialogPanelController(model:)`. AOMCore는 `FilesDialogPanelHosting` 프로토콜(attach, move, detach)만 안다 |
| `openFilesPage` | `FilesModule.openPage()` |
| `systemPreference` | `CFPreferenceStore().value(_:domain:)`(스크린샷 폴더). CFPreferenceStore는 앱의 `SystemToolError`에 묶여 있어 내리지 않았다 |
| `runAutomation` | `ActionExecutor.registeredTriggers`, `WorkflowVariables.set/remove`, `ActionExecutor.executeActions`(Folder Rules의 "Run an automation") |
| `runAsAdministrator` | `SystemToolsCommand.runAsAdministrator`(관리자 권한 복사) |
| `folderRulesStatus` | `AOMModuleStatusBoard.folderRules`. AOMCore는 `AOMModuleStatusLine` 프로토콜만 안다 |
| `showHUD` | `GestureHUD.shared.show(title:detail:)` |

### 2.3 값을 앱이 바꾼다

`FolderRulesMessage.tone`은 디자인 토큰 `AOMTone`이었다. AOMCore는 디자인 토큰을 모르므로 `FolderRulesMessage.Tone`(success, warning, danger, info)을 두고
Folder Rules 페이지 모델이 `AOMTone`으로 바꾼다.

### 2.4 옮기며 생긴 경고

FolderRulesEngine.swift에 경고 8개가 새로 났다(Swift 6 언어 모드라면 오류)("capture of … with non-Sendable type … in a '@Sendable' closure").
internal 구조체는 컴파일러가 `Sendable`로 추론하지만 public 구조체는 추론하지 않는다. 그래서 `public`이 된
`FolderRuleApproval`, `FolderRuleActivity`, `FolderRuleMemory`, `FolderRulesEnvironment` 등을 백그라운드 클로저가 잡을 때 경고가 난다.
Swift 5 모드라 오류는 아니고 동작도 같다. 합친다면 이 타입들에 `Sendable`을 명시해야 한다.

## 3. 잰 것

모두 CI에서 쟀다. 로컬 빌드는 하지 않았다.

### 3.1 테스트

tests.yml run 49104012686(5a822185): 첫 실행에 통과했다. 테스트 1,567개, 건너뜀 17, 실패 0.
도우미·확장이 앱 소스를 컴파일하는 형식 검사도 통과했다.

### 3.2 빌드 시간

`release-timing.yml`의 `refs` 작업으로, 기준 3b346428과 이 브랜치를 한 러너에서 번갈아 빌드했다.
이 실험을 위해 `refs`에 두 가지를 더했다(c7ea865e, 7bf4aa44).

- `view_commit`: UI만 바꾼 실제 커밋의 변경을 되돌린 것을 네 번째 편집으로 쓴다. 3b346428 자신이다:
  AOMMenuBarCraftPanel.swift 하나, +8/−15. 릴리스에서는 처음부터 빌드한 뒤 같은 scratch에서 이 편집만 다시 빌드한다.
- 빌드마다 모듈별로 새로 쓴 오브젝트 파일 수를 센다(`AOMCore-t 0/296`은 296개 모두 그대로).

| run | 구성 | 릴리스 순서 |
|---|---|---|
| 49105228632 | 디버그, 릴리스 | 기준 → 분리 후 |
| 49105243727 | 디버그, 릴리스 | 분리 후 → 기준 |
| 49113075042 | 디버그, 릴리스(오브젝트 수 포함) | 기준 → 분리 후 |

#### 릴리스(`-c release`, build-and-sign.sh와 같은 플래그)

| run | 처음부터: 기준 | 분리 후 | 비 | 뷰 커밋 뒤 증분: 기준 | 분리 후 | 비 |
|---|---|---|---|---|---|---|
| 49105228632 | 1,289.3 s | 1,083.3 s | 0.840 | 1,129.4 s | 925.1 s | 0.819 |
| 49105243727 | 1,281.0 s | 1,374.9 s | 1.073 | 1,089.3 s | 997.8 s | 0.916 |
| 49113075042 | 1,335.9 s | 1,434.4 s | 1.074 | 1,085.4 s | 894.8 s | 0.824 |
| 기하 평균 | | | 0.989 | 평균 1,101.4 s | 939.2 s | 0.852 |

- 처음부터 빌드: 바뀌지 않았다. 7.38과 같다.
- 뷰 커밋 뒤 증분: 세 run 모두, 두 순서 모두 분리 후가 빨랐다. 평균 162 s(−15%).
  - 두 경우 모두 AOMCore는 다시 컴파일하지 않았다. 새로 쓴 오브젝트가 `AOMCore-t 0/272`(기준), `0/296`(분리 후)이고,
    처음부터 빌드할 때 AOMCore 파일에서 나던 경고(기준 10곳, 분리 후 18곳)가 하나도 나오지 않는다. 빌드 작업은 6개뿐이다.
  - 앱 모듈은 둘 다 통째로 다시 컴파일했다. 전체 모듈 최적화(WMO)라서다. 앱 파일 70곳의 경고가 모두 다시 나온다.
    새로 쓴 앱 오브젝트는 2개뿐인데, 빌드 시스템은 내용이 같은 오브젝트를 다시 쓰지 않기 때문이다.
    그래서 오브젝트 수는 무엇이 바뀌었는지를 보여 줄 뿐, 무엇을 컴파일했는지는 보여 주지 않는다.
  - 즉 줄어든 162 s는 기준의 앱 모듈이 뷰 하나 때문에 Files·Folder Rules 서비스까지 다시 최적화하던 시간이다.
    옮긴 줄은 앱 모듈의 3.4%인데 시간은 15% 줄었다. 두 가지로 설명된다. 이 서비스들이 줄 수보다 최적화에 비쌌을 수 있다.
    또는 모듈 경계 너머로는 인라인·특수화가 되지 않아 앱 모듈이 할 일이 줄었을 수 있다. 후자라면 실행 비용이 생길 수 있다
    (7.38의 Audio 첫 방문, design-7.38.md §6). 둘을 가르는 측정은 하지 않았다.

#### 디버그(`--build-tests`, tests.yml과 같다)

처음부터 빌드, 순서는 기준-1, 분리 후-1, 분리 후-2, 기준-2:

| run | 기준-1 | 분리 후-1 | 분리 후-2 | 기준-2 | 분리 후 ÷ 기준 |
|---|---|---|---|---|---|
| 49105228632 | 721.1 s | 406.2 s | 329.2 s | 477.6 s | 0.613 |
| 49105243727 | 706.3 s | 579.0 s | 443.3 s | 582.3 s | 0.793 |
| 49113075042 | 595.0 s | 613.9 s | 522.7 s | 772.6 s | 0.831 |

세 run 모두 분리 후가 빨랐다(기하 평균 0.74). 하지만 같은 코드의 두 빌드가 한 run 안에서 30%까지 다르고(49113075042의 기준 595.0 s와 772.6 s),
기준이 늘 처음과 마지막 자리에 있다. 그래서 차이라고 하지 않는다. 설명 하나는 있다. 테스트를 함께 빌드하면 앱 모듈은 두 번 컴파일되지만
(`AllOfMacOS-p`와 testable 변형, 각 578개), AOMCore는 한 번만 컴파일된다. 다만 옮긴 줄의 양으로는 26%를 설명하지 못한다.
tests.yml은 디버그 빌드를 캐시에서 되살리므로 처음부터 빌드하는 일은 드물다.

증분(각 편집을 분리 전·후의 두 번째 처음 빌드 위에 차례로 쌓는다. 늘 기준이 먼저다):

| 편집 | 49105228632 | 49105243727 | 49113075042 | 비의 기하 평균 | AOMCore 오브젝트 새로 씀(49113075042) |
|---|---|---|---|---|---|
| AOMFormatters 주석(이미 AOMCore) | 9.6 → 12.1 s | 13.3 → 13.7 s | 12.5 → 14.4 s | 1.14 | 0/272, 0/296 |
| AOMFormatters에 멤버 하나 추가 | 496.0 → 493.4 s | 505.3 → 452.4 s | 495.4 → 433.2 s | 0.92 | 1/272, 1/296 |
| StatisticsView 주석 | 97.8 → 79.7 s | 59.2 → 55.6 s | 96.7 → 71.0 s | 0.83 | 0/272, 0/296 |
| 뷰 커밋(3b346428 되돌림) | 123.1 → 104.2 s | 85.4 → 104.7 s | 96.4 → 88.5 s | 0.98 | 0/272, 0/296 |

- 뷰만 바꾸면 AOMCore는 전에도 후에도 다시 컴파일하지 않는다. 디버그는 바뀐 파일과 그 파일에 기대는 파일만 컴파일하므로,
  기준에서도 뷰 하나 때문에 Files·Folder Rules 서비스를 다시 컴파일할 까닭이 없다. 새로 쓴 앱 오브젝트도 기준 1개, 분리 후 2개다.
  실제 뷰 커밋은 0.98로 같다.
  주석 편집의 0.83은 분리 후가 늘 두 번째로 빌드된 순서 탓일 수 있다.

### 3.3 실제 릴리스에 닿는 곳

release.yml은 AOMCore가 바뀌지 않았으면 AOMCore의 컴파일 결과를 캐시에서 되살린다("core-only", scripts/aom_build_cache.py).
이 키는 `AOMCore/`, `AOMMenuBarNative/`, 빌드 파일로 만들고, 앱 소스는 따로 확인한다. 최근 릴리스 8번 중 5번이 core-only였다
(49047004126–49102433656). §3.2의 "뷰 커밋 뒤 증분"이 바로 이 경로다.

대가도 같은 키에서 나온다. 옮긴 파일을 바꾸는 커밋은 이제 AOMCore를 바꾸는 커밋이 되어, 처음부터 빌드한다.
main의 최근 first-parent 커밋 400개(2026-11-25 – 12-13)에서 Swift를 바꾼 커밋은 311개다. 이 중:

| | 분리 전 | 분리 후 |
|---|---|---|
| AOMCore를 바꿔 처음부터 빌드 | 22 | 43(옮긴 파일만 바꾼 21개가 더해진다) |
| core-only로 빌드 가능 | 289 | 268 |

- 계산: 268 × 162 s 절약 대 21 × 196 s 손실이다(분리 후 처음부터 1,297.5 s − 기준 증분 1,101.4 s). 순 이득은 약 39,000 s,
  Swift 커밋 하나에 약 126 s다. 릴리스는 커밋마다가 아니라 push마다 빌드하므로 이 계산은 대략이다.
- 실제 release.yml의 빌드는 러너에 따라 core-only끼리도 1,279–1,752 s로 흔들린다. 162 s는 같은 러너에서만 보이는 크기다.

## 4. 결론: 조건부 go

- 디버그 빌드가 빨라지는가: 아니다(no-go). UI만 바꿀 때 디버그는 전에도 이 서비스들을 다시 컴파일하지 않았다.
  개발 중 반복과 tests.yml의 캐시된 빌드에는 이득이 없다.
- UI만 바꾼 뒤의 릴리스 빌드가 빨라지는가: 그렇다. 같은 러너에서 평균 1,101 → 939 s(−15%)다. 세 run, 두 순서에서 모두 같은 방향이었다.
  release.yml은 대부분 이 경로(core-only)로 빌드한다.
- 대가:
  - 옮긴 파일을 바꾸는 커밋(최근 Swift 커밋의 7%)은 core-only를 잃는다. 이것을 빼도 순 이득이다.
  - 코드: +268줄, `public` 750곳, 명시 생성자 8개, 앱이 채우는 훅 12개다. 훅 탓에 호출처를 찾을 때 한 단계를 더 건넌다.
  - 새 경고 8개(§2.4).
  - 실행 비용은 재지 않았다.

합치려면 먼저 두 가지가 필요하다.

1. 실행 비용 확인: perf-bench로 Files와 Folder Rules 페이지를 기준과 번갈아 잰다. 7.38에서는 분리만 비교한 벤치에서 Audio 첫 방문이 1.8배 느려졌다.
2. 새 경고 제거: 공개 값 타입에 `Sendable`을 명시한다.

다음 후보는 줄 수로 고르지 않는다. 이번에 3.4%를 옮겨 15%가 줄었듯이, 릴리스 시간은 줄 수와 비례하지 않는다.
`release-timing.yml`의 passtime(SIL 패스 시간을 함수별로 합산)으로 앱 모듈에서 최적화가 비싼 서비스를 찾고,
그중 잘 바뀌지 않는 것을 고른다. 이번에 쓴 방법은 그대로 다시 쓸 수 있다. 역참조 스캔, `AOMAppHooks`, 범위를 따지는 `public` 삽입이다.

## 5. 7.55.0에 합침

- 7.55.0에 `7bf4aa44`까지 합쳤다(UI만 바꾼 릴리스가 이 경로를 탄다).
- §2.4의 경고 8개: 규칙 큐로 넘기는 값 6종(`PassInput`, `FolderRuleApproval`, `FolderRuleApprovalRequest`,
  `FolderRuleActivity`, `FolderRulesEnvironment`, `FolderRuleMemory`)을 `@unchecked Sendable`로 표시했다. 옮기기 전과
  같은 동작이고, 공개 타입이라 추론되지 않던 것을 적어 준 것이다.
- 실행 비용: perf-bench(release, 기준 7.54.1 `0f0978c8`과 한 러너에서 번갈아 3회, run 49121943480).
  재방문(rebuilt, n 9) 중앙값은 Files 286.8 → 289.2 ms(+0.8%), Folder Rules 334.7 → 342.5 ms(+2.3%)로 잡음 안이다.
  Folder Rules 첫 방문(n 3)은 382 → 444 ms였지만, 손대지 않은 System Tools도 437 → 513 ms(+17%), Activity는 −12%로
  첫 방문은 이 표본에서 ±15% 흔들린다. 창 다시 열기(CPU 256 vs 258 ms)와 유휴(0%, 155 MB)는 같다. 7.38의 Audio처럼
  느려진 곳은 보이지 않아 합쳤다.
