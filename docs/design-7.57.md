# 7.57: 한 가족의 색, 한 번만 컴파일되는 앱, 검수 잔여 항목

기준은 7.56.0(f1e6997e)이다. 숫자는 모두 CI 실행이나 저장소에서 잰 값이다.

## 1. 색: 도구 색을 한 가족으로

### 문제(7.56.0)

- 사이드바 마크가 시스템 원색과 어두운 사용자 색이 섞여 있었다. 밝기는 OKLCH L 0.48–0.77, 채도는 0.01–0.24로 제각각이었다.
- 사이드바 위 대비(그래픽 기준 3:1)를 못 넘는 색이 있었다.
  - Light: Clipboard 주황 2.03:1.
  - Dark: Automation 2.32:1, Workspace 2.37:1, Activity 2.84:1.
- 상태 색과 겹쳤다.
  - Clipboard가 경고 주황(systemOrange) 그 자체였다.
  - Folder Rules는 성공 초록 가까이, Audio는 위험 빨강 바로 옆이었다.
  - Clipboard, Focus, Text Actions 세 개가 모두 주황 계열이었다.

### 새 팔레트

모든 도구 색은 모양(appearance)마다 같은 밝기와 채도를 가진다(`Color.aomInk`). 값은 sRGB 24비트이고 순서는 Light, Dark, Increase Contrast Light, Increase Contrast Dark다.

| 도구 | 이름 | Light | Dark | IC Light | IC Dark |
|---|---|---|---|---|---|
| Capture | orchid | #B85CCD | #D88EE9 | #9745AA | #E8B1F5 |
| Clipboard | coral | #D85D12 | #DE8D75 | #AF4804 | #F3B6A4 |
| Text Actions | gold | #A68703 | #CCA504 | #7D6505 | #DDC26C |
| Files | blue | #0484EA | #63ADFE | #0269BD | #98C8FE |
| Folder Rules | emerald | #06955D | #36BF7F | #05774A | #7FD5A5 |
| Focus | rose | #E04C78 | #FD83A1 | #B9355F | #FEAEBE |
| Automation | periwinkle | #7D71F0 | #A29FFF | #6457C9 | #BEBEFE |
| Window Tiling | cyan | #038EAA | #02B9DC | #067288 | #62D2F0 |
| Audio | fuchsia | #D052A8 | #EF87CA | #AC3B89 | #FAACDC |
| System Tools | teal | #02928A | #0CBDB3 | #09746E | #5CD6CD |
| Workspace | graphite | #7E828C | #A6A9B1 | #646870 | #C1C4CA |
| Activity | slate | #6983B2 | #94AAD2 | #516891 | #B4C5E3 |
| Menu Bar | lavender | #8E79AF | #B3A2CF | #725F8F | #CBBEE1 |

### 잰 값

상태 색은 macOS 26 이후 값을 썼다. Light는 #34C759, #FF8D28, #FF383C이고 Dark는 #30D158, #FF9230, #FF4245다.

| | Light | Dark |
|---|---|---|
| 사이드바(#F6F6F6 / #383838) 대비 | 3.19–3.57:1(가장 낮은 것은 Text Actions의 금색) | 4.56–5.02:1 |
| 도구 색 밝기 폭(OKLab L) | 0.044 | 0.039 |
| 사이드바 이웃끼리 가장 가까운 거리 | 0.112(System Tools/Activity) | 0.108(Audio/Menu Bar) |
| 상태 색과 가장 가까운 거리 | 0.088(Focus/위험) | 0.078(Folder Rules/성공) |

- Increase Contrast에서는 흰 바탕 위 5.57–5.62:1, #2A2A2A 위 8.17–8.23:1이다.
- 첫 Dark 코랄 #F58F5F는 macOS 26의 Dark 주황 #FF9230과 0.044밖에 떨어지지 않았다. CI의 `AOM757Tests`가 이를 잡았고, 조금 차분한 #DE8D75로 바꿨다(주황과 0.088).

### 테스트가 지키는 것(AOM757Tests, macOS가 그리는 그대로 색을 풀어서 잰다)

- 모든 사이드바 마크가 두 모양 모두에서 사이드바 위 3:1 이상이다.
- 도구 색의 밝기 폭은 0.06 이하다.
- 사이드바 이웃끼리는 0.1보다 멀다.
- 어떤 도구 색도 성공·경고·위험 색과 0.07 안에 들지 않는다.

## 2. 빌드: 앱을 라이브러리로

- 문제: 앱이 실행 파일 타깃(`executableTarget`)이었다. 그래서 테스트 빌드는 앱 모듈을 두 번 컴파일했다.
  하나는 실행 파일, 하나는 테스트가 링크할 testable 사본이다.
  7.54 refs 실행(49113075042)에서 `AllOfMacOS-p 578/578`과 `AllOfMacOS--…-testable-t 578/578`로 보였다.
  앱 파일 하나를 고칠 때마다 두 벌이 다시 컴파일됐다.
- 바꾼 것: 앱은 라이브러리 타깃 `AllOfMacOS`가 됐다. 실행 파일 `AOMMain`은 `AOMLauncher.main()`을 부르는 한 줄이다.
  제품 이름, 바이너리 이름, 테스트가 가져오는 모듈 이름은 그대로다.
- 릴리스 컴파일러 캐시(`scripts/aom_build_cache.py`)도 따라 바꿨다.
  - 앱 오브젝트 폴더는 `AllOfMacOS-t.build`다.
  - 앱의 모듈 맵과 헤더는 앱 몫이다.
  - `AOMMain`의 파일은 앱 소스로 센다.
  - 실행 파일의 오브젝트는 캐시하지 않는다. 빌드가 다시 쓴다.

### 잰 값(run 49195389288, 같은 러너에서 base f1e6997e와 head 443236cc)

| 빌드(테스트 포함 디버그) | 7.56 | 7.57 | 차이 |
|---|---|---|---|
| 깨끗한 빌드(각 두 번) | 609.1초, 537.0초 | 341.9초, 296.1초 | 평균 573 → 319초(−44%) |
| 페이지 뷰 파일에 주석 한 줄 | 80.1초 | 41.2초 | −49% |
| AOMCore에 internal 멤버 하나 | 460.3초 | 271.0초 | −41% |
| AOMCore에 주석 한 줄 | 12.8초 | 12.8초 | 같음 |

- 오브젝트 목록이 원인을 보여 준다.
  - 7.56: `AllOfMacOS-p 558/558`과 `AllOfMacOS--…-testable-t 558/558`, 두 벌.
  - 7.57: `AllOfMacOS-t 558/558` 한 벌. 실행 파일 쪽은 `AllOfMacOS-p 1/1`(`main.swift` 하나)이다.
- 릴리스 빌드는 원래 앱을 한 번만 컴파일했다(7.56에도 testable 사본이 없다).
  같은 러너에서 base가 먼저 1,394.0초, head가 나중에 1,071.9초였다.
  나중 빌드가 16–17% 빠른 순서 효과(7.38 기록) 안이라 라이브러리 분리의 몫으로 세지 않는다.
- 릴리스 레이아웃도 확인했다: 앱 오브젝트가 `Release/AllOfMacOS-t.build`, 실행 파일의 것이 `AllOfMacOS-p.build`다.
  `aom_build_cache.py`가 가정한 그대로다.
- 되돌린 뷰 커밋(be29bb6d)은 양쪽 다 컴파일 오류로 끝났다(그 커밋을 되돌리면 `MenuBarLayout`이 읽는 값이 사라진다).
  그래서 그 줄은 비교에 쓰지 않았다.
- 테스트 작업에서도 보였다: 앱 파일 하나만 바뀐 실행에서 빌드가 85.5초였다(run 49198373231, 캐시 있음).

### 릴리스 최적화 시간이 가는 곳(run 49193601879, 7.57의 타입별 합산)

- 앱 모듈의 WMO 컴파일은 벽시계 1,212초다.
  - SIL 최적화 703초. WMO에서는 직렬이다.
  - LLVM 164초.
  - IRGen 155초.
  - 타입 검사 152초.
- 함수 단위로 2 ms 이상 걸린 패스를 모두 더하면 121초다. 나머지는 모듈 전체를 도는 패스다.
  - sil-deadfuncelim 46초.
  - loadable-address 28초.
  - loop-invariant-code-motion 21초.
  - ownership-model-eliminator 18초.
- 타입별로는 QuickCommandPalette 16.9초(함수 230개), AOMAppHooks 8.7초(함수 2개), BTTPresetImport 3.7초, SettingsCatalog 2.6초, AOMMarkdown 2.3초 순이다.
  한 서비스가 몰아 쓰는 곳은 없다. 모듈 전체 패스가 크기에 비례해서 나머지를 쓴다.
- 이상치는 `AOMAppHooks.install()` 하나였다.
  시작할 때 한 번 도는 30줄짜리 함수인데, 함수 시그니처 최적화가 8.0초를 썼다.
  `@_optimize(none)`로 최적화를 건너뛴다. 이 함수가 설치하는 클로저는 각자 따로 최적화된다.
- 다음 후보는 QuickCommandPalette.body다. destroy-addr-hoisting이 약 9번, 합쳐 5.5초를 쓴다. `.onReceive` 사슬을 함수로 나누면 줄어들 수 있다.
  UI만 바꾼 빌드를 더 줄이려면 잘 바뀌지 않는 서비스를 AOMCore로 옮긴다(7.55 방식). 이때 위 표를 기준으로 고른다.

## 3. 줄 수: 기능을 그대로 두고 줄일 수 있는 양

7.56.0 기준으로 1,077개 파일, 267,816줄이다. 코드 217,779줄, 주석 29,392줄, 빈 줄 20,645줄이다.

| 모듈 | 전체 줄 |
|---|---|
| AllOfMacOS | 194,819 |
| AOMCore | 41,348 |
| 테스트 | 25,197 |

- 중복 코드:
  - 60토큰 창 정확 일치 복제는 약 3,625줄(1.7%)이다.
  - 식별자를 바꾼 복제까지 세면 약 8,396줄(3.9%)이고, 대부분 표(액션 메타데이터, BTT 가져오기 표, 캡처 설정)다.
  - 가장 큰 파일들 안의 반복은 적다. CaptureStudioView는 2,405줄 중 130줄이다.
- 죽은 코드: Periphery 3.8.0(code-health 49194347724)이 쓰이지 않는 선언 172개를 보고했다. 저장소 전체 파일과 대조했다.
  - 대부분은 다음 중 하나였다.
    - 테스트 훅.
    - `$`로 바인딩해 읽는 `@State`.
    - 페이지를 다시 그리려고 둔 `@AppStorage`.
    - 참조를 붙잡아 두려고 둔 observer.
    - 외부 도우미 빌드가 컴파일하는 파일.
  - 정말 죽은 것은 6줄이었고 지웠다.
- 버전 이력 주석은 주석 27,583줄 중 2,481줄이다. 결정의 이유라서 남겼다.
- 결론: 기능을 하나도 빼지 않고 줄일 수 있는 양은 3–5%다. 큰 파일은 모두 서로 다른 기능이다.
  크게 줄이려면 기능을 빼야 한다.

### 테스트(사용자 요청: "테스트도 많이 날려봐, 빌드가 너무 느려")

- 7.56의 테스트 작업(run 49194691128): 354초 중 빌드 253초, 테스트 1,580개 실행 80초.
  릴리스에서는 테스트 작업(5.9분)이 서명 빌드(28.7분)와 병렬로 돌아서 릴리스 시간에 들어가지 않는다(7.56.0 run 49188971233).
- 테스트 1,581개를 문자열 리터럴을 지운 본문으로 분류했다.
  - 동작 테스트 1,323개.
  - 소스와 동작을 함께 보는 테스트 104개.
  - 소스 파일의 글자만 보는 핀 137개.
  - 저장소 전체를 훑는 규칙 스캐너 17개.
- 지운 것(101개, 1,131줄, 7.56 기준 약 25초):
  - DESIGN.md의 "Rules the tests hold"에 이름이 없는 클래스의 핀과 스캐너.
  - 한도 없는 벤치마크(`testBurstMeasurement`, 10.9초).
  - 파이썬 웹 서버를 띄우던 테스트(5.9초).
  - 7.37에 지운 코드를 모든 파일에서 찾던 테스트(4.4초).
- 줄인 것: 저장소 지도 테스트가 파일 1만 개 대신 1천 개를 만든다(5.3초 → 약 0.5초).
- 결과: 테스트 1,480개를 48.6초에 실행하고 실패 0(run 49198373231).
  같은 러너 종류에서 자르기 전에는 1,581개에 68.7초(run 49196411208), 7.56은 80.3초였다.
  자른 뒤 첫 실행에서 7.57.0 What's New 문구의 "Colours"가 철자 규칙(`AOM742Tests`)에 걸려 "Colors"로 고쳤다.
- 남긴 것: 동작 테스트, DESIGN.md가 이름을 대는 규칙 테스트, 보안 검사.
  남은 가장 느린 테스트(`PaletteProcess` 종료 무시 4.3초)는 SIGTERM 뒤 3초 유예와 SIGKILL을 확인하는 유일한 테스트다.

## 4. 검수 잔여 항목(AOM-7.55.0 통합 검수)

- F01: 폴더 규칙 큐가 주고받는 값 타입 다섯 개는 7.55 이동 뒤로 `@unchecked Sendable`이었다.
  - 해당 타입: FolderRuleApproval, FolderRuleApprovalRequest, FolderRuleActivity, FolderRuleMemory, PassInput.
  - 이제 컴파일러가 확인하는 `Sendable`이다. 이 타입들이 담는 파일 정보, PDF 내용, 단계 기록, 되돌리기도 함께 `Sendable`이다.
  - `FolderRulesEnvironment`(클로저 묶음)와 `FolderRulesRunner`(클래스)는 그대로 둔다.
- F05: 메뉴 막대 패널은 화면 폭에서 양쪽 8pt를 뺀 것보다 넓어지지 않는다. 그래서 화면 왼쪽 밖에서 시작하지 않는다.
  화면을 모르면 아이콘 아래 가운데에 놓인다. 7.56까지는 아이콘에 오른쪽을 맞췄다.
- F07: `try!` 32개는 모두 상수 정규식이고 입력에 닿지 않는다.
  `fatalError` 11개 중 10개는 쓰지 않는 `init(coder:)`다.
  남은 하나(`AOMScriptCommand.route`)는 sdef가 이름을 대지 않는 추상 메서드다. 네 명령은 모두 이를 덮어쓴다.
