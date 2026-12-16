# AOM 8.4: 큼직하고 반응하는 버튼, 잘 읽히는 글씨, 가려지지 않는 정보

8.4.0(빌드 2026121604)에 적용했다. 사용자가 바란 것은 네 가지다.

- 버튼이 큼직할 것
- 누르면 반응할 것
- 글씨가 너무 작지 않을 것
- 그러면서도 필요한 정보는 계속 보일 것

이 문서는 근거와 측정, 규칙, 적용 순서를 정리한다. §1–§7은 계획 때 쓴 그대로 두었다. 실제로 바꾼 것은 §8, CI 결과는 §9, 참고 자료는 §10에 있다.

## 1. 근거

### 1.1 Apple

| 출처 | 내용 | AOM에 쓰는 법 |
|---|---|---|
| HIG Accessibility | macOS 컨트롤 크기는 기본 28×28 pt, 최소 20×20 pt다. 베젤이 있는 요소는 주변에 약 12 pt, 베젤이 없는 요소는 약 24 pt 여백을 둔다. | 아이콘만 있는 버튼의 클릭 영역을 24에서 28로 키운다. |
| HIG Buttons | 버튼의 클릭 영역은 일반 규칙으로 44×44 pt 이상이다. 직접 만든 버튼에는 반드시 눌림 상태를 둔다. 눌림 상태가 없으면 버튼이 반응하지 않는 것처럼 느껴진다. 한 화면에 강조 버튼은 한두 개만 두고, 선택지끼리는 크기가 아니라 스타일로 구분한다. | 직접 만든 ButtonStyle 11개가 모두 눌림에 반응해야 한다. 페이지마다 큰 버튼은 하나만 둔다. |
| HIG Typography | macOS 글씨는 기본 13 pt, 최소 10 pt다. Body 13, Callout 12, Subheadline 11, Footnote와 Caption은 10이다. macOS는 Dynamic Type을 지원하지 않는다. | 읽는 문장은 12 pt 이상으로 한다. 글씨 크기 조절은 앱이 직접 해야 한다. |
| WWDC25 「Build an AppKit app with the new design」(310) | Tahoe에서 mini·small·medium 컨트롤이 조금 커져 라벨 주변 여백과 클릭 영역이 늘었다. 앱을 여는 이유가 되는 가장 중요한 동작에는 새 extra large 크기를 쓴다. 인스펙터와 팝오버처럼 빽빽한 곳은 예전 크기를 요청할 수 있다(`prefersCompactControlSizeMetrics`). large와 extra large는 캡슐 모양이다. | 페이지의 주 동작은 크게, 인스펙터·팝오버·표는 작게 둔다. |
| WWDC25 「Build a SwiftUI app with the new design」(323) | 토글, 세그먼트, 슬라이더가 조작하는 동안 Liquid Glass로 바뀌며 반응한다. 빽빽한 곳은 `controlSize`로 작게 하고, 중요한 동작에는 extra large 버튼을 쓴다. | 시스템 컨트롤은 그대로 두고, AOM이 직접 그린 버튼에 같은 반응을 준다. |
| HIG Playing haptics (macOS) | Force Touch 트랙패드에서는 드래그나 포스 클릭에 Alignment, Level change, Generic 세 패턴만 쓴다. 남용하지 말고, 끌 수 있게 한다. | AOM은 이미 두 곳에서 Alignment를 쓴다. Audio 볼륨이 100 %를 지날 때와 창 스냅이고, 창 스냅 햅틱은 끌 수 있다. 더 늘리지 않는다. |
| Control Center (Tahoe) | 컨트롤마다 Small, Medium, Large를 고를 수 있다. Medium부터 아이콘 아래 이름이 보이고, Small은 버튼만 남는다. | 큰 버튼은 아이콘에 이름과 상태를 함께 보여준다. |
| macOS 사이드바 아이콘 크기, Xcode Navigator Size | 작게·보통·크게 중에 고르면 사이드바 글씨 크기도 같이 바뀐다. | 크기 설정이 필요해지면 이 세 단계 방식을 따른다(8.4에서는 미룸, §6). |

### 1.2 다른 앱과 연구

- **Raycast** (2022 리디자인)
  - 검색창을 키우고 목록 아이콘을 16 px에서 20 px로 25 % 키웠다.
  - ⌘K 뒤에 숨어 있던 동작을 아래쪽 액션 바로 꺼내, 기본 동작(↵)과 단축키를 늘 보여준다.
  - 빽빽한 화면을 원하는 사람에게는 Compact Mode를 따로 준다.
- **iStat Menus**: 메뉴마다 큰 스위치로 켜고 끈다.
- **SoundSource**: 소스별 레벨 표시와 음소거를 메뉴 막대에서 바로 보여준다.
- **NN/g, Fitts의 법칙**
  - 클릭 대상이 클수록 빠르고 실수가 적다.
  - 아이콘에 라벨을 붙이면 클릭 대상 자체가 커진다.
  - 보이지 않는 여백만 키워서는 부족하다. 사람은 작아 보이는 대상 앞에서 여전히 속도를 줄인다.
  - 주요 동작은 더 크게 만들 만하다.
- **NN/g, 점진적 공개와 복잡한 앱 설계**
  - 자주 쓰는 것은 처음부터 보이게 하고, 드문 것은 요청할 때 보인다.
  - 중요한 정보는 눈에 띄게 둔다.
- **WCAG 2.2**: 클릭 대상은 최소 24×24, 글씨 대비는 4.5:1이다.

### 1.3 기드라 (Oracle aom40-1214)

GPL 앱을 뺀 37개 앱, 함수 558,609개에서 API 이름만 셌다. 숫자는 그 이름이 나오는 함수 수다. 0이라고 해서 쓰지 않는다는 증거는 아니다.

| API 이름 | 쓰는 앱 수 | 많이 쓰는 앱 | 읽은 것 |
|---|---|---|---|
| `isPressed` (SwiftUI) | 7 | PastePal 9, SaneBar 8, Homerow 7, AlDente 4 | 눌림 상태를 직접 그리는 것은 흔한 방식이다. |
| `ButtonStyleConfiguration` | 8 | SaneBar 26, PastePal 23, Crisp 21 | 위와 같다. |
| `setHighlighted` (AppKit) | 8 | Mac Mouse Fix 3, eqMac 2, PastePal 2 | 위와 같다. |
| `mouseDown` | 21 | Audio Hijack 52, Lunar 42, Capso 22, Yoink 21 | 위와 같다. |
| `scaleEffect` | 3 | Crisp 50, ForkLift 7, PastePal 2 | 크기 변화로 반응하는 앱은 드물다. 그래서 반응의 중심은 색 변화로 하고, 크기 변화는 큰 버튼과 타일에만 쓴다. |
| `ControlSize` 타입, `setControlSize` | 10, 12 | ForkLift 235, Crisp 159, Capso 66 | 컨트롤 크기를 일부러 정하는 앱이 많다. |
| `systemFontSizeForControlSize` | 9 | Scroll Reverser, SwiftBar, Audio Hijack, Capso | 버튼 글씨를 컨트롤 크기에 맞춘다. AOM은 `AOMButtonMetrics.font`가 이미 그렇게 한다. |
| `prefersCompactControlSizeMetrics` | 1 | Mac Mouse Fix 2 | Tahoe의 커진 컨트롤을 예전 크기로 되돌리는 앱은 거의 없다. |
| `GlassButtonStyle`, `GlassProminentButtonStyle` | 2 | PastePal 12·15, Homerow 4·7 | macOS 26의 유리 버튼은 이미 쓰는 앱이 있다. |
| `performFeedbackPattern` (햅틱) | 4 | Marta 4, eqMac 3, PastePal 3, Yoink 1 | 햅틱은 드물고, 쓰는 곳도 드래그와 슬라이더 같은 장면이다. |
| `sensoryFeedback`, `DynamicTypeSize` | 0 | — | macOS에는 Dynamic Type이 없다. |
| `truncationMode`, `minimumScaleFactor`, `ViewThatFits` | 9, 7, 3 | ForkLift 109(`truncationMode`) | 공간이 모자랄 때는 줄임표를 쓰는 앱이 가장 많다. 글씨를 줄이는 앱도 있지만 AOM은 읽는 글씨를 줄이지 않는다. |
| 동작 줄이기 확인(`accessibilityDisplayShouldReduceMotion`, `accessibilityReduceMotion`) | 5, 4 | Audio Hijack 8, Pure Paste 5, PastePal 3 | 눌림의 크기 변화는 동작 줄이기 설정을 따른다. |

## 2. AOM의 지금 상태 (8.3.0 측정)

| 항목 | 지금 | 어디서 |
|---|---|---|
| 설정 행의 컨트롤 | 모두 small. 스위치는 모두 mini(DESIGN R24) | `AOMSettingRow`(312곳)와 `AOMToggleRow`(138곳)가 강제 |
| 직접 지정한 `.controlSize(.small)` | 210곳, 79개 파일 | |
| `.controlSize(.mini)` | 14곳. 그중 5곳은 로딩 표시, 9곳은 실제 컨트롤 | |
| `.controlSize(.large)`, `.extraLarge` | 5곳, 0곳 | |
| 아이콘 버튼 클릭 영역 | 24×24 pt(macOS 기본 28보다 작음) | `AOMIcon.hitArea`, `AOMIconButton` 50곳 |
| 버튼 높이 | small 22, regular 26, large 32, extra large 38 | `AOMButtonMetrics` |
| 11 pt 글씨(`AOMFont.caption` = Subheadline) | 557곳, 138개 파일. 설정 행 설명도 11 pt | |
| 10 pt 글씨(`AOMFont.badge`, `.caption2`) | 51곳 + 10곳. 단축키 키캡과 배지 | |
| 행 높이 | 한 줄 30, 설명이 있으면 38 | `AOMSize.rowStandard`, `rowDetail` |
| 눌림 | 채움 10 %, 0.12 s, 크기 변화 없음(DESIGN §6 "Nothing scales") | ButtonStyle 11개 |
| 호버해야 보이는 동작·정보 | 호버 분기 19곳 중 약 8곳(Clipboard 카드·스튜디오, Capture 스튜디오, Quick Access 오버레이, 기능 목록, 자동화 행 등) | |
| 한 줄로 자르기 `.lineLimit(1)` | 315곳, 109개 파일. 글씨가 커지면 잘릴 수 있는 후보 | |

8.3 스냅샷에서 작게 보인 곳은 다음과 같다.

- **System Tools**: Display Tools 카드의 "Open…"·"Toggle" 버튼, Status 줄의 11 pt 글씨
- **Audio**: "Mixer / Devices & Effects" 전환, 목록·격자 전환, "Mix" 선택, "+", 각 행의 옵션 아이콘
- **Workspace**: Quick Actions의 키캡, Recent Work의 "Open"
- **Folder Rules**: "Edit Rule", "Test a File", "Refresh", "Review Selection…"

반대로 메뉴 막대 패널의 큰 타일(Area, History, Show All, Window)과 System Tools의 Quick Toggles 타일은 이미 사용자가 원하는 모양에 가깝다.

## 3. 8.4 규칙 (DESIGN.md 개정안)

### R1. 크기는 중요도에 따라 정한다

| 대상 | 지금 | 8.4 |
|---|---|---|
| 페이지마다 그 페이지를 여는 이유인 동작 하나 | regular 또는 large | extra large(38 pt) |
| 카드와 페이지의 버튼 | small(22) | regular(26) 이상 |
| 설정 행의 팝업과 스테퍼 | small | regular |
| 설정 행의 스위치 | mini | small |
| 아이콘만 있는 버튼 | 24×24 | 28×28 |
| 행 높이 | 30 / 38 | 36 / 44 |
| 인스펙터, 팝오버, 표 | small | small 유지(Apple이 허용하는 빽빽한 곳의 예외) |

- 큰 버튼(extra large, 강조 스타일)은 페이지마다 하나만 둔다(HIG: 강조 버튼은 한 화면에 한두 개).
- 같은 묶음의 선택지는 같은 크기로 두고, 추천하는 것만 스타일로 구분한다. 크기가 다른 버튼을 나란히 두면 어수선해 보인다(HIG Buttons).

AOM 버튼은 `AOMButtonMetrics`로 직접 그리므로 macOS 14·15에서도 같은 높이로 보인다. SwiftUI의 `.extraLarge`는 macOS 26 전까지 large로 처리되지만 AOM 버튼에는 영향이 없다.

### R2. 글씨

- 읽는 문장은 12 pt(Callout) 이상으로 한다. 설정 행 설명도 11에서 12로 올린다.
- 11 pt(Subheadline)는 시간, 단위, 개수 같은 꼬리표에만 쓴다.
- 키캡과 배지는 10 pt에서 11 pt로 올리고, 10 pt는 쓰지 않는다.
- 위계는 크기를 줄여서가 아니라 굵기와 색으로 만든다.

### R3. 누르면 반응한다

- 버튼과 타일은 누르는 동안 97 %로 살짝 들어가고, 채움이 한 단계 진해진다. 손을 떼면 짧은 스프링(약 0.2 s)으로 돌아온다.
- 행과 카드는 채움만 바뀌고 크기는 그대로 둔다. 목록 전체가 출렁이지 않게 하기 위해서다.
- 동작 줄이기가 켜져 있으면 크기 변화 없이 채움만 바뀐다.
- 토글, 세그먼트, 슬라이더는 시스템 컨트롤을 그대로 쓴다. macOS 26에서는 시스템이 직접 반응을 보여준다.
- 햅틱은 새로 더하지 않는다.
  - 이미 있는 두 곳(Audio 볼륨이 100 %를 지날 때, 창 스냅)이 HIG의 Alignment 뜻과 맞는다. 창 스냅 햅틱은 설정에서 끌 수 있다.
  - 일반 클릭에는 쓰지 않는다. 클릭은 트랙패드가 이미 손에 느낌을 준다.

### R4. 정보는 가리지 않는다

- 상태 값은 버튼 옆이나 아래에 한 줄로 늘 보인다. Control Center의 Medium처럼 이름과 상태를 함께 둔다.
- 툴팁에만 있는 정보는 두지 않는다. 툴팁은 화면에 보이는 짧은 말의 긴 설명일 때만 쓴다.
- 폭이 모자라면 글씨를 줄이지 않고 배치를 바꾼다(`ViewThatFits`). 가로 배치를 세로로 바꾸고, 라벨을 아이콘과 툴팁으로 바꾸는 것은 마지막 단계에서만 한다.
- 이름과 경로는 가운데를 줄이고, 숫자는 줄이지 않는다.
- 호버해야 보이는 동작 약 8곳은 늘 보이는 작은 버튼이나 ⋯ 메뉴로 바꾼다. 다만 썸네일 위 버튼처럼 다른 앱도 호버로 보여주는 곳은 그대로 둔다.
- 드물게 쓰는 설정은 페이지 끝의 Advanced로 옮겨, 커진 행 때문에 한 화면에 보이는 양이 줄어드는 것을 메운다.

## 4. 적용 순서

1. **공통 부품**: 여기만 고쳐도 앱 전체가 바뀐다.
   - `AOMSettingRow`, `AOMRowSwitchStyle`, `AOMIconButton`(`AOMIcon.hitArea`), `AOMSize.rowStandard`·`rowDetail`
   - `AOMFont.badge`와 행 설명 글씨
   - ButtonStyle 11개의 눌림 반응: `AOMPrimaryButtonStyle`, `AOMSoftButtonStyle`, `AOMTintedButtonStyle`, `AOMDestructiveButtonStyle`, `AOMRowButtonStyle`, `SystemTileButtonStyle`, `QuickAccessPillStyle`, `QuickAccessIconStyle`, `CaptureHoverActionStyle`, `TextActionBarButtonStyle`, `PinnedControlButtonStyle`
   - DESIGN.md §6과 R24 개정
2. **자주 쓰는 화면**: Workspace, System Tools, Audio, 메뉴 막대 패널, Launcher. 각 페이지의 주 동작 하나를 extra large로 하고, small 버튼을 regular로 바꾼다.
3. **나머지**: Capture, Clipboard, Files, Folder Rules, Focus, Automation, Window Tiling, Settings. 호버 전용 동작 약 8곳을 정리한다.

## 5. 확인 방법

- **린트**
  - 행과 카드 안의 `.controlSize(.mini)`가 로딩 표시를 빼고 0곳일 것
  - 28 pt보다 작은 아이콘 버튼이 0곳일 것
  - 문장에 쓰인 10 pt 글씨가 0곳일 것
  - 직접 만든 ButtonStyle이 모두 `isPressed`에 반응할 것
  - 핵심 화면의 호버 전용 동작이 0곳일 것
- **스냅샷**
  - 최소 창 크기 980×652에서 라이트와 다크 모두 잘리거나 겹치는 곳이 없을 것
  - `.lineLimit(1)` 315곳 중 글씨가 커진 줄을 우선 볼 것
- **테스트**: 행 높이나 글씨 크기를 단정하는 테스트가 있으면 assert만 고치고, 새 테스트는 더하지 않는다.

## 6. 하지 않을 것

- **모든 것을 크게 만들기**: Fitts의 법칙은 중요한 대상을 크게 하라는 뜻이다. 빽빽한 곳은 Apple도 예외로 둔다.
- **`minimumScaleFactor`로 읽는 글씨 줄이기**
- **보이지 않는 여백만 키우기**: NN/g에 따르면 사람은 작아 보이는 대상 앞에서 여전히 속도를 줄인다.
- **모든 클릭에 햅틱 주기**: HIG가 남용하지 말라고 한다.
- **글씨·컨트롤 크기 설정(작게·보통·크게)을 8.4에 넣기**
  - macOS에는 Dynamic Type이 없고, 37개 앱 중 `DynamicTypeSize`를 쓰는 앱도 없다.
  - 먼저 하나의 더 큰 기본값으로 맞춘다.
  - 빽빽함이 아쉬워지면 Xcode의 Navigator Size나 Raycast의 Compact Mode처럼 단계를 더한다.

## 7. 예상 영향

- 행 높이가 한 줄 행은 30에서 36으로 20 %, 설명이 있는 행은 38에서 44로 16 % 늘어난다. 한 화면에 보이는 설정 행은 15–20 % 줄어든다.
- 그 만큼은 드문 설정을 Advanced로 옮기고, 넓은 창에서 카드 두 개를 나란히 두어 메운다.
- 거의 모든 스냅샷이 바뀌므로, 8.4는 화면을 하나씩 보면서 확인해야 한다.

## 8. 8.4.0에 적용한 것

계획과 달라진 숫자: 버튼 높이를 계획(regular 26, extra large 38)보다 한 단계씩 더 올려, 공개된 기준선에 맞췄다.

| 크기 | 8.3 | 8.4 | 기준 |
|---|---|---|---|
| mini | 18 | 20 | HIG: macOS 컨트롤 최소 20×20 |
| small | 22 | 24 | WCAG 2.5.8: 24×24 |
| regular | 26 | 28 | HIG: macOS 컨트롤 기본 28×28 |
| large | 32 | 36 | |
| extra large | 38 | 44 | HIG Buttons: 클릭 영역 44×44 |

large와 extra large는 macOS 26처럼 캡슐 모양이다. 글씨도 크기를 따라 한 단계씩 올렸다(mini 11, extra large Title 3).

**공통 부품** (앱 전체에 바로 퍼진다)
- 행: `AOMSize.rowStandard` 30→36, `rowDetail` 38→44, `rowSingle` 26→30, `rowDouble` 38→42.
- 설정 행(`AOMSettingRow`, 450여 곳): 팝업과 스테퍼 small→regular, 스위치 mini→small.
- 아이콘 버튼(`AOMIconButton` 50곳): 24→28 pt. 전에는 호버 채움만 있었는데, 누르면 채움이 진해지고 살짝 들어간다.
- 글씨: `AOMFont.caption` Subheadline 11→Callout 12(557곳), `AOMFont.badge` 10→11(51곳).
- 페이지(`AOMPage`)와 알림(`AOMNotice`)의 기본 컨트롤 small→regular. 빈 페이지의 시작 버튼(`AOMEmptyState`) regular→large.

**눌림 반응** (R3)
- `AOMMotion.pressScale` 0.97, `pressSpring`(response 0.22, damping 0.62)을 더했다.
- 버튼 스타일 12개가 모두 반응한다. 버튼과 타일 10개는 97 %로 들어가고, `AOMRowButtonStyle`은 메뉴 막대 패널의 Quick Actions 격자에서만 들어간다(`dips: true`). 목록 행은 채움만 바뀐다. 나머지 2개(Destructive, Tinted)는 Soft를 감싸서 그대로 따라온다.
- 동작 줄이기가 켜져 있으면 크기는 그대로, 채움만 바뀐다.

**페이지와 카드**
- 직접 지정한 `.controlSize(.small)` 23곳을 뺐다(System Tools 타일 버튼, Hardware Care, Display Refresh, Audio의 Refresh·EQ·Edit…·Center·Read Again, Capture Studio 본문 3곳, Menu Bar 페이지 3곳, Settings의 Launcher·Menu Bar 버튼 4곳 등). 남은 188곳은 인스펙터, 팝오버, 표, 떠 있는 믹서, 메뉴 막대 패널, 로딩 표시다.
- 행과 카드 안의 `.controlSize(.mini)` 9곳(로딩 표시 제외)을 small로 올렸다. 남은 mini는 로딩 표시 5곳뿐이다.
- 28 pt보다 작던 아이콘 버튼 3곳(메뉴 막대 줄의 버튼, 레이아웃 편집기의 펼침 화살표, 녹화 막대의 다시 시작)을 28로 올렸다. 색 견본 옆의 +와 기호 격자는 견본 크기에 맞춰 두었다.
- 숫자로 박힌 10–11 pt 글씨 24줄(8개 파일: 선택 영역 크기, HiDPI 배지, ⌘숫자 키캡, 터치 표시, Launcher AI 태그 등)을 한 단계 올렸다. 아이콘 글리프 3곳은 그대로 두었다.

**가려진 정보** (R4)
- 기능 목록의 페이지 단축키가 호버할 때만 보이던 것을 늘 보이게 했다.
- Clipboard Studio 카드의 Copy·Pin·Delete와 Clipboard 패널 카드의 Rename이 선택된 카드에서도 보인다. 키보드로 고른 카드에서도 손이 닿는다.
- 썸네일 위의 버튼(Capture Studio, Quick Access 오버레이)은 다른 캡처 앱처럼 호버로 둔다.
- 나머지 호버 분기(자동화 행, 칩, Launcher 행)는 채움만 바꾸는 곳이라 정보가 숨지 않는다.

**하지 않은 것**
- 페이지마다 extra large 버튼 하나: 주 동작이 하나로 정해지는 페이지가 빈 페이지뿐이라, 빈 페이지의 시작 버튼만 large로 했다. 버튼을 억지로 키우면 HIG가 말하는 "크기 대신 스타일로 구분"에 어긋난다.
- 드문 설정을 Advanced로 옮기기: 스냅샷에서 행이 커져 정말 넘치는 페이지가 보일 때 한다.
- 새 햅틱, 크기 설정: §6 그대로.

## 9. CI 결과 (커밋 9f9b6f1b)

| 확인 | 결과 |
|---|---|
| 테스트(run 49697475566) | 통과. 1,699개 실행, 17개 건너뜀, 실패 0. 테스트 코드는 고치지 않았다(행 높이·글씨 크기를 단정하는 테스트가 없었고, `testButtonScaleGrowsWithControlSize`는 새 높이로도 통과) |
| 경고 | 바꾼 파일의 경고 5개는 모두 이번에 건드리지 않은 줄(AOMTokens 344, AppAudioMixer 118·851, QuickAccessOverlay 721·723)에 있던 것 |
| 스냅샷(run 49697479357) | 라이트·다크 모두 통과, 47장씩 |
| 린트(§5) | 행과 카드의 `.controlSize(.mini)` 0곳(로딩 표시 5곳 제외), 직접 만든 ButtonStyle 12개 모두 눌림에 반응, 문장에 쓰인 10 pt 글씨 0곳 |

스냅샷은 980×652에서 한 장씩 보았다(Workspace, Automation, Window Tiling, Capture, Clipboard, Audio, System Tools, Activity, Folder Rules, Text Actions, Files, Focus, Menu Bar, Settings, 메뉴 막대 패널, System Tools 다크). 잘리거나 겹친 곳은 없었다.

- System Tools의 "Open…"·"Toggle"·"Show Chart"·"Menu Bar Stats", Audio의 "Mix" 메뉴와 "+", Folder Rules의 "Edit Rule"·"Test a File"·"Refresh"·"Review Selection…", Workspace의 "Turn On"이 28 pt로 커졌다.
- Capture 상단 줄(Capture Area부터 Record Screen까지)과 S·M·L·List는 980 폭에 그대로 들어간다.
- 설정 행은 설명이 12 pt로 커지고 행이 높아졌지만, General 화면의 Appearance·Startup·Launcher 세 묶음이 한 화면에 들어간다.

CI가 확인하지 못하는 것: 누를 때 들어가는 움직임 자체(스냅샷은 정지 화면), 동작 줄이기를 켠 상태, 빈 페이지의 large 버튼(스냅샷 화면에 빈 페이지가 없다), 선택한 클립보드 카드의 버튼.

## 10. 참고 자료

이번 주제로 60여 개를 찾았고, 그중 실제로 쓴 것만 적는다. 8.3의 139개는 `docs/design-8.3.md`에 있다.

**Apple**

1. HIG Accessibility — https://developer.apple.com/design/human-interface-guidelines/accessibility
2. HIG Typography — https://developer.apple.com/design/human-interface-guidelines/typography
3. HIG Buttons — https://developer.apple.com/design/human-interface-guidelines/buttons
4. HIG Playing haptics — https://developer.apple.com/design/human-interface-guidelines/playing-haptics
5. HIG Toggles — https://developer.apple.com/design/human-interface-guidelines/toggles
6. HIG Layout — https://developer.apple.com/design/human-interface-guidelines/layout
7. HIG Toolbars — https://developer.apple.com/design/human-interface-guidelines/toolbars
8. HIG Keyboards — https://developer.apple.com/design/human-interface-guidelines/keyboards
9. WWDC25 310, Build an AppKit app with the new design — https://developer.apple.com/videos/play/wwdc2025/310/
10. WWDC25 323, Build a SwiftUI app with the new design — https://developer.apple.com/videos/play/wwdc2025/323/
11. WWDC25 356, Get to know the new design system — https://developer.apple.com/videos/play/wwdc2025/356/
12. AppKit updates (`prefersCompactControlSizeMetrics`, extra large) — https://developer.apple.com/documentation/updates/appkit
13. ControlSize.extraLarge — https://developer.apple.com/documentation/swiftui/controlsize/extralarge
14. NSHapticFeedbackManager — https://developer.apple.com/documentation/appkit/nshapticfeedbackmanager
15. accessibilityReduceMotion — https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion
16. focusable(_:interactions:) — https://developer.apple.com/documentation/swiftui/view/focusable(_:interactions:)
17. Use Control Center on Mac — https://support.apple.com/guide/mac-help/quickly-change-settings-mchl50f94f8f/mac
18. Increase font size and icons on Mac — https://support.apple.com/guide/mac-help/increase-font-size-and-icons-mchld786f2cd/mac
19. Change Appearance settings on Mac (Sidebar icon size) — https://support.apple.com/guide/mac-help/change-appearance-settings-mchlp1225/mac

**macOS 팁**

20. MacMost, Control Center 사용자 지정(Medium부터 이름 표시) — https://macmost.com/10-tips-to-customize-control-center-on-your-mac.html
21. Tom's Guide, Tahoe Control Center 크기 — https://www.tomsguide.com/computing/macos/how-to-customize-the-control-center-in-macos-tahoe-26
22. Xcode Navigator Size — https://apple.stackexchange.com/questions/222704/how-to-increment-the-font-size-of-the-xcode-ui

**다른 앱**

23. Raycast, A fresh look and feel — https://www.raycast.com/blog/a-fresh-look-and-feel
24. Raycast, Launch Week Summary — https://www.raycast.com/blog/launch-week-summary
25. Raycast Manual, Action Panel — https://manual.raycast.com/action-panel
26. Raycast Manual, Search Bar(Compact Mode) — https://manual.raycast.com/search-bar
27. iStat Menus, Getting started — https://bjango.com/help/istatmenus6/gettingstarted/
28. SoundSource, Menu Bar Controls — https://www.rogueamoeba.com/support/manuals/soundsource/?page=menu-bar-controls
29. Fantastical, Mini Window — https://flexibits.com/blog/2022/04/mini-window-big-productivity-getting-the-most-from-fantastical-for-macs-mini-window/
30. CleanShot X, Features — https://cleanshot.com/features
31. Things, Show and Hide the Sidebar — https://culturedcode.com/things/support/articles/3238254/
32. Linear, Contextual command menu — https://linear.app/changelog/2019-10-07-contextual-command-menu
33. 1Password, Sidebar — https://support.1password.com/sidebar/

**연구와 표준**

34. NN/g, Fitts's Law — https://www.nngroup.com/articles/fitts-law/
35. NN/g, Touch Targets — https://www.nngroup.com/articles/touch-target-size/
36. NN/g, Progressive Disclosure — https://www.nngroup.com/articles/progressive-disclosure/
37. NN/g, Complex Applications — https://www.nngroup.com/articles/complex-application-design/
38. NN/g, Utilize Available Screen Space — https://www.nngroup.com/articles/utilize-available-screen-space/
39. WCAG 2.2, Target Size (Minimum) — https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum
40. WCAG 2.2, Contrast (Minimum) — https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum
