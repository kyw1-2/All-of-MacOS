# AOM UI/UX 외부 레퍼런스 조사 · 적용 명세서

- 작성: 2026-12-16
- 기준 코드: `origin/main` `0f947ee8` (8.7, "launcher answers, Focus sessions and inline script arguments")
- 기준 규칙: main의 `DESIGN.md`("Native Workbench"), `docs/design-8.0-benchmark-ko.md`(앱 93개), `docs/design-8.4.md`(큰 버튼·12 pt)
- 조사 방법: Exa 웹 검색 18회 + **crawl4ai 크롤링 11회**(사이트 통째 크롤링 2회, 병렬 수집 3회·18개 URL, 검색어 필터 크롤링 6회). 공식 문서·개발사 블로그·변경 기록·WWDC 세션 원문 우선, 리뷰 기사는 공식 자료가 없을 때만.
- 크롤링으로만 얻은 자료: Raycast·CleanShot·Paste의 **변경 기록 전체**(검색 결과엔 최신 몇 줄만 나옴), SoundSource 6 매뉴얼, Bartender 7(macOS 27용) 공식 페이지, Ice README. §6에 따로 모았다.
- 범위: 8.0 벤치마크에 이미 있는 "앱 이름 + 한 줄 판단"은 반복하지 않는다. **8.0 이후 새로 나온 자료(WWDC26, Linear 2026-03, Raycast v2 2026-05, Bartender 6)와, 8.0 표에 한 줄로만 있던 앱의 구체적인 동작**을 모았다.

> 이 문서는 겉모습을 베끼자는 문서가 아니다. 각 앱에서 "왜 쓰기 편한가"에 해당하는 동작 규칙만 뽑고, AOM 화면에 어떻게 옮길지와 완료 기준을 적는다.

---

## 0. 요약

| # | 발견 | 출처 | AOM 영향 | 우선 |
|---|---|---|---|---|
| 1 | **macOS 27에서 사이드바 아이콘이 다시 색을 갖는다**(앱 강조색, 항목별 tint 가능). 사이드바는 창 가장자리까지 붙고, 선택 항목은 semibold | WWDC26 Keynote·SOTU·AppKit 세션 | `DESIGN.md` 규칙 8 "neutral SF Symbols"와 충돌. 시스템 기본값을 따라가도록 규칙 갱신 필요 | **P0** |
| 2 | macOS 27: Liquid Glass 투명도 슬라이더(사용자 설정), Show Borders 환경값이 macOS에도 생김, 창 모서리 반경 통일, 떠 있는 제목이 있으면 스크롤 가장자리 효과가 hard-edge로 | WWDC26 | AOM이 직접 그린 glass·테두리가 사용자 설정을 따르는지 점검 | **P0** |
| 3 | macOS 27: 눌린 glass가 살짝 튀는 **bounce 효과**(컨트롤·버튼에만, "조금만") | WWDC26 AppKit 세션 | 8.4의 "누르면 반응" 요구와 직결. 직접 그린 97 % dip을 시스템 효과로 바꿀 수 있는지 검토 | P1 |
| 4 | Linear 2026 리프레시: **사이드바를 몇 단계 어둡게**, 구분선 줄이고 부드럽게, 아이콘 수·크기 축소, 모든 화면에서 헤더 버튼 위치 통일 | Linear 블로그 2026-03-12 | 페이지별 헤더 동작 위치 통일, 구분선 감사 | P1 |
| 5 | Raycast v2: 네이티브처럼 느끼게 하는 규칙 — 포인터 커서 금지, **대부분의 컨트롤에 hover 강조 없음**, 설정은 별도 창, 팝오버는 창 밖으로 나갈 수 있는 실제 창, 화면 전환 시 깜빡임 0 | Raycast 블로그 2026-05-14 | AOM의 "행 hover 5 % fill" 규칙 재검토 | P1 |
| 6 | Raycast 액션 바: 왼쪽에 현재 화면 이름과 **토스트**, 오른쪽에 주 동작과 단축키. ⌘K 안에서 단축키·별칭을 **바로 지정** | Raycast 블로그 2022, 매뉴얼 | 런처 footer에 실행 결과 토스트, ⌘K 패널에서 단축키 지정 | P1 |
| 7 | Superhuman: 마우스로 실행해도 **단축키를 가르쳐 준다**, ⌘K가 실행과 학습을 겸함, 반응 100 ms 이하(목표 50 ms) | Superhuman 블로그 | 버튼 툴팁·결과 토스트에 키캡 | P2 |
| 8 | Paste 검색: 입력하는 동안 **필터 토큰을 제안**해 검색창 안에 넣음(종류·앱·핀보드·날짜·기기), Return 한 번은 결과로 이동, 한 번 더 Return은 붙여넣기 | Paste 도움말 | Clipboard·런처 검색 범위 지정 방식 | P1 |
| 9 | Hazel: 규칙 편집 중 파일 하나를 골라 **조건마다 ✓/✗**를 실시간 표시, ✓/✗를 누르면 실제 속성값 | Noodlesoft 매뉴얼 | Folder Rules "왜 안 맞았는지" | P1 |
| 10 | CleanMyMac 5: 스캔 결과를 **타일**로 요약 → 타일마다 체크박스·Review → 실행. 꺼진 모듈은 흐리게 + Enable. 우클릭으로 **무시 목록** | MacPaw 지원 문서 | Free Up Space에 무시 목록(현재 코드에 없음) | P1 |
| 11 | 권한 온보딩 정석: 권한 하나씩, Required/Optional 구분, 정확한 설정 패널로 이동, **허용되면 실시간으로 체크 전환**, Screen Recording은 재실행 버튼 | 공개 저장소 3곳(ZoomIt for Mac 등) | 첫 실행·권한 화면 점검 | P1 |
| 12 | NN/g 빈 상태 3원칙: 상태를 알린다, 배울 단서를 준다, 바로 가는 길을 준다. **로딩이 끝나기 전에 "없음"을 띄우지 않는다** | NN/g | 모든 빈 상태 감사 | P1 |
| 13 | **macOS 27.3에서 권한이 또 바뀌었다**: Raycast는 새 "앱 보호(app protection)" 권한 안내를 추가, SoundSource는 AirPlay 권한이 둘로 갈라져 별도 Helper 앱이 필요해짐 | Raycast 변경 기록, SoundSource 매뉴얼(크롤링) | AOM 권한 화면·AirPlay 경로가 27.3에서 깨지지 않는지 즉시 확인 | **P0** |
| 14 | Bartender 7: **Screen Recording 없이도 동작**(권한이 없으면 항목 그림 대신 앱 아이콘), 마우스 커서를 전혀 움직이지 않음 | Bartender 7 공식(크롤링) | Menu Bar 지도·캡처 기능의 권한 없는 상태 대체 표시 | P1 |

심각도 정의
- **P0**: 시스템(macOS 27) 기본 동작과 AOM 규칙이 부딪혀, 그대로 두면 AOM만 다른 앱처럼 보이는 것
- **P1**: 사용 흐름이 확실히 짧아지거나 실수가 줄어드는 것
- **P2**: 다듬기

---

## 1. 플랫폼 기준: macOS 27 (WWDC26)에서 바뀐 것

이 Mac은 Darwin 27(macOS 27)이다. 8.0 벤치마크와 `DESIGN.md`는 macOS 26(Tahoe) 기준으로 쓰였다.

| 변화 | 원문 요지 | 현재 AOM 규칙 | 요구 |
|---|---|---|---|
| 사이드바 아이콘 색 복귀 | "icons in the sidebar regain their color using your app's accent color … List and Label APIs provide these updates automatically and support customizing the tint per item" | 규칙 8: `List(.sidebar)` + neutral SF Symbols, 색 타일 금지 | **R-01** 아래 참고 |
| 사이드바가 창 가장자리까지 | 떠 있는 사이드바 → edge-to-edge. 선택 항목은 semibold. 사이드바 위 bordered 툴바 항목도 glass | "시스템이 가장자리를 그리게 둔다" — 방향 일치 | 사이드바 안에 직접 넣은 여백·배경이 없는지 확인 |
| 통일된 툴바 | 내용이 떠 있는 바 아래로 스크롤되면 상단에 균일한 툴바 배경이 생겨 글씨를 읽히게 함. 표준 툴바는 자동 | 툴바 배경 직접 그리지 않음 — 일치 | `safeAreaBar` 등 직접 만든 바가 scroll edge effect에 등록됐는지 확인 |
| hard-edge 자동 전환 | 자동 `NSScrollEdgeEffectStyle`은 제목 같은 떠 있는 글자가 있으면 hard-edge | — | 페이지 상단 상태줄이 내용 위에 떠 있다면 hard-edge로 보이는지 스냅샷 확인 |
| Liquid Glass 슬라이더 | 시스템 설정 > 모양에서 매우 투명 ~ 완전 tint. 이미 Liquid Glass를 쓴 앱엔 자동 적용 | AOM 직접 glass는 최대 3곳 | **R-02** |
| Show Borders | macOS 27에서 "show borders" 환경값 지원 | 1 pt 테두리는 Increase Contrast 또는 Show Borders일 때만 — 이미 규칙에 있음 | 실제로 `accessibilityShowButtonShapes`/새 환경값을 읽는지 확인 |
| 창 모서리 반경 통일 | 모든 창이 같은, 더 작은 반경 | `AOMRadius.object` 14 고정 | **R-03** 창 가장자리에 붙는 요소는 `containerConcentric` |
| glass bounce | "glass subtly bounces when clicked … use with controls and buttons … A little goes a long way" | 직접 만든 버튼 97 % dip(`pressSpring`) | **R-04** |
| 메뉴 아이콘 | macOS/iPadOS에서 메뉴 아이콘은 기본 숨김. 핵심 동작에만 보이게 하는 API | — | 컨텍스트 메뉴에 아이콘을 모두 달았다면 핵심 1~2개만 남김 |
| 예전 디자인 opt-out 제거 | Xcode 27로 다시 빌드하면 새 디자인 강제 | — | CI가 Xcode 27로 올라가는 시점에 스냅샷 전체 재촬영 |

macOS 26 기준(WWDC25)으로 여전히 유효한 것:
- 툴바 항목은 종류별로 자동으로 glass에 묶인다. 상태 글자처럼 **누를 수 없는 항목은 glass를 빼야** 한다(`isBordered = false`). 안 빼면 버튼처럼 보인다.
- 강조할 툴바 항목은 `prominent` 스타일(강조색 tint), 새 내용이 있으면 badge.
- 컨트롤 크기: mini~medium은 둥근 사각형, large·extra-large는 캡슐. extra-large는 "사람들이 이 앱을 여는 이유가 되는 동작"에만. 빽빽한 인스펙터는 `prefersCompactControlSizeMetrics`.
- 사이드바는 2단계까지, 중요한 항목을 맨 아래 두지 않는다(창 아래가 화면 밖으로 나갈 수 있음).

---

## 2. 앱별 레퍼런스: 확인한 동작과 AOM 적용

각 항목은 "확인한 사실 → 왜 잘 되는가 → AOM에 옮길 것" 순서다. 요구 번호(R-xx)는 §4 목록과 연결된다.

### 2.1 Raycast — 런처, 액션 패널, "네이티브처럼"

확인한 사실
- 디자인 원칙은 세 가지: fast, simple, delightful (2022 리디자인 글).
- 검색창을 키우고 목록 아이콘을 16→20 px로 키웠다. 이유: 읽기 전에 아이콘으로 먼저 찾는다.
- 작게 숨어 있던 ⌘K 버튼을 **하단 액션 바**로 바꿨다. 왼쪽은 현재 명령 이름과 토스트(진행·결과), 오른쪽은 지금 가능한 동작과 단축키. "세 개의 부품을 하나로 합쳤다".
- 액션 패널: ↵ = 첫 번째(주) 동작, ⌘↵ = 두 번째, ⌥↵ = 세 번째. 섹션(즐겨찾기·설정·딥링크·관리)으로 묶이고, 입력하면 섹션을 무시한 평면 목록으로 필터링된다.
- ⌘K 안에서 **단축키 지정과 별칭 지정**을 바로 한다. 녹화기에는 명령 이름과 아이콘, "키를 누르세요", 현재 단축키, 지우기 버튼이 있다.
- 목록 끝에서 ↑/↓를 누르면 검색 기록을 오간다. ⌘↑/⌘↓는 섹션 이동.
- v2(2026-05)의 "네이티브처럼" 규칙: 커서를 손가락 모양으로 바꾸지 않는다 / 대부분의 컨트롤에 hover 강조가 없다 / 설정은 모달이 아니라 별도 창 / 팝오버·툴팁은 창 밖으로 나갈 수 있는 실제 창 / 화면이 나타날 때 깜빡임 없음. 요약하면 "보기보다 동작이 맞아야 한다".

AOM에 옮길 것
- **R-10** 런처 footer 왼쪽에 실행 결과·진행 토스트를 붙인다(별도 HUD를 띄우지 않음). 오른쪽은 지금처럼 "Return이 하는 일 · Actions ⌘K".
- **R-11** 런처 ⌘K 패널에 "단축키 지정…"을 넣고, 패널 안에서 녹화한다(설정 창으로 보내지 않음). 충돌하면 그 자리에서 충돌 대상 이름을 보여 준다.
- **R-12** ⌘↵, ⌥↵을 두 번째·세 번째 동작으로 고정하고 footer에 키캡으로 보인다.
- **R-13** hover 규칙 재검토(§3.4).

### 2.2 Linear — 차분한 화면(2024 리디자인, 2026-03 리프레시)

확인한 사실
- 2026 원칙 1 "얻지 않은 주의를 끌지 마라": 목적지에 도착한 뒤에도 사이드바가 너무 밝았다 → **몇 단계 어둡게**. 탭은 화면 폭 전체 대신 작게.
- 아이콘이 너무 많았다 → 수를 줄이고 크기를 낮추고, 팀 아이콘의 색 배경 제거.
- 원칙 2 "구조는 보이지 말고 느껴져야 한다": 구분선이 이유 없이 늘어났다 → 줄이고, 모서리를 둥글게, 대비를 낮춤.
- 공유·링크 복사·PR 열기 같은 **헤더 동작이 화면마다 다른 곳에 있었다** → 프로젝트·이슈·리뷰·문서에서 같은 자리.
- 기본 라이트·다크를 차가운 파란 회색에서 **조금 따뜻한 회색**으로(너무 따뜻하면 탁해짐).
- 테마를 98개 변수 대신 **기본색·강조색·대비 3개**로 생성(LCH 색공간). 대비 변수 하나로 고대비 테마를 자동 생성.
- 색을 빠르게 맞추려고 앱 안 개발 도구에 토큰 조절기를 만들고, 결과를 JSON으로 Figma에 넣었다.

AOM에 옮길 것
- **R-20** 페이지 헤더 동작 위치 표준화: "상태(왼쪽) · 보기 선택(가운데) · 주 동작 1개 + 더보기(오른쪽)" 같은 고정 슬롯을 정하고 13개 페이지를 표로 대조한다.
- **R-21** 구분선 감사: 그룹(배경 fill)과 구분선이 겹치는 곳에서 구분선을 뺀다. 목표는 페이지당 구분선 수를 세어 전후 비교.
- **R-22** 디버그 메뉴에 토큰 조절기(canvas·group·object 명도, 강조 대비)를 두고, 스냅샷 CI에 그 값을 넘겨 비교 촬영. 사람이 눈으로 고르는 시간을 줄인다.

### 2.3 Superhuman — 속도와 단축키 학습

확인한 사실
- 100 ms 규칙(Gmail 개발자 Paul Buchheit): 이보다 빠르면 즉시 반응으로 느낀다. Superhuman은 50 ms 이하를 목표로, 메일 렌더 32 ms까지 줄였다.
- 애니메이션은 최소한. 화면 안에 **단축키 힌트**를 보여 주고, ⌘K로 찾아 실행하면 **다음엔 쓸 단축키를 알려 준다**.
- "다음 동작을 뻔하게 만들어라. 망설임이 몰입을 죽인다." "하나만 뺀다면 무엇을 뺄까? 빼고 다시 묻는다."
- 명령 팔레트 규칙: 어디서나 같은 키로 열고 같은 키로 닫는다, 닫으면 직전 포커스로 돌아간다, 명령은 한곳에 모은다(⌘K와 ⌘P를 나누지 않는다).

AOM에 옮길 것
- **R-30** 마우스로 버튼을 눌렀고 그 동작에 단축키가 있으면, 결과 토스트 끝에 키캡을 한 번 보인다(같은 동작은 하루 3회까지만).
- **R-31** 반응 시간 예산: 페이지 전환·런처 입력·클립 선택은 첫 프레임 100 ms 이내. 8.0 리뷰(P0-3)에서 지적된 signpost 측정과 같은 지표를 쓴다.
- **R-32** 앱 안 ⌘K(런처가 아닌 메인 창)가 닫힐 때 직전 포커스로 돌아가는지 테스트.

### 2.4 Paste — 클립보드 검색과 붙여넣기 흐름

확인한 사실
- 열자마자 바로 타이핑하면 검색. 입력하는 동안 **필터를 제안해 검색창 안에 토큰으로** 넣는다: 종류(텍스트·링크·이미지·파일·색), 앱, 핀보드, 날짜, 기기. 켜진 필터는 항상 검색창에 보이고 조합할 수 있다.
- 키보드만으로: 검색어 → Return(검색창에서 결과로 포커스 이동, 필터는 유지) → ←/→ 이동 → Return(붙여넣기). Tab은 검색창↔결과 전환. 결과가 나오면 항상 하나가 선택돼 있다.
- ⌘1~9 Quick Paste, ⇧를 더하면 일반 텍스트로. Space는 Quick Look, ⌘E 편집, ⌘R 이름 바꾸기.
- Paste Stack(⇧⌘C): 여러 개 복사 → 순서대로 하나씩 붙여넣기.
- 창 높이를 줄이면 자동으로 Compact 모드. 여러 화면이면 지금 작업 중인 화면에 뜬다.
- 이미지 안 글자도 검색된다. Finder에서 복사한 이미지는 "이미지"가 아니라 "파일"로 분류된다고 문서에 명시.

AOM에 옮길 것
- **R-40** Clipboard·런처 검색에 "입력 중 필터 제안 → 토큰" 방식을 쓴다. 지금 런처의 범위 메뉴(7.67)는 유지하되, `app:`·`type:`처럼 입력에서도 같은 범위로 들어가게 한다.
- **R-41** "Return = 결과로 이동, 두 번째 Return = 실행" 규칙이 한글 조합 규칙(`DESIGN.md` 런처 절)과 부딪히지 않는지 테스트 케이스로 고정.
- **R-42** 분류 규칙을 화면에 쓴다: Finder에서 복사한 이미지는 "파일"로 보이는 이유를 빈 결과 문구에 한 줄로.

### 2.5 CleanShot X — 캡처 직후의 흐름

확인한 사실
- 캡처 직후 작은 Quick Access Overlay: 복사·저장·닫기·고정·주석·업로드. 위치·크기 변경, **자동 닫힘 시간과 그때의 동작(저장 후 닫기 / 그냥 닫기)**, **최근에 닫은 오버레이 복원**, 다중 화면, 스와이프 제스처, 오버레이 동작별 단축키.
- ⌘C를 누르면 복사하고 창이 사라진다. Esc면 버린다. 저장 대화상자가 남지 않는다.
- All-in-One: 단축키 하나로 모든 캡처 모드. **마지막 영역을 기억**해 다시 찍기.
- 주석: 이미지 밖으로 화살표를 그리면 캔버스가 자동으로 늘어난다. 번호 표시(Counter)를 지우면 나머지가 다시 매겨진다. Spotlight(나머지 어둡게). 하단 "Drag me" 손잡이.
- 캡처 기록: 종류별 필터, 최대 1개월.

AOM에 옮길 것
- **R-50** 캡처 오버레이의 자동 닫힘 동작을 "닫기 / 저장 후 닫기" 중 고르게 하고, 닫은 직후 메뉴 막대 패널에서 "방금 닫은 캡처 다시 열기"를 제공(코드에 restore 계열 흔적이 있으니 노출 위치만 점검).
- **R-51** Capture 주석: 캔버스 밖 그리기 시 자동 확장, Counter 재번호. 이미 있다면 테스트로 고정.

### 2.6 SoundSource 5 — 믹서를 덜 복잡하게

확인한 사실(디자이너 본인 글 + 6.0 매뉴얼 크롤링)
- 4.0은 "거품 안의 거품 안의 거품"이었다 → 중첩 모양을 걷어 냈다. 선택 표시는 행 전체 폭.
- 고급 이퀄라이저는 **팝오버로** 옮겨 기본 창을 단순하게. 팝오버는 고정(pin)해 떠 있게 할 수 있다.
- **소리를 내는 앱이 자동으로 목록에 나타나고, 멈춘 뒤 잠시 남았다가 사라진다.** 5.0은 15초, **6.0은 60초 동안 테두리만 있는 레벨 미터("Recent Noise Indicator")로 남겨 '방금 뭐가 소리 냈지?'에 답한다.** 설정은 기억한다. 별표(즐겨찾기)를 누르면 항상 보인다.
- 메뉴 막대 아이콘이 기본 출력의 **볼륨 레벨과 음소거를 그대로 보여 준다.** 앱별 미터를 메뉴 막대에 둘 수 있고, 미터를 클릭하면 음소거.
- System / Applications 구역을 접을 수 있고, Compact 보기가 있다.

AOM에 옮길 것
- **R-60** Audio 앱 목록 규칙을 "지금 소리 내는 앱 + 최근 60초(소리 없는 동안은 미터를 테두리만) + 즐겨찾기"로 명시하고, 사라질 때 설정을 잃지 않는지 테스트.
- **R-61** AOM 메뉴 막대 아이콘(또는 Sound 카드)에 현재 볼륨·음소거 상태가 보이는지 확인. 사용자가 아이콘만 보고 상태를 알 수 있어야 한다.
- **R-62** Audio 고급 설정(EQ 등)은 행 안에 펼치지 말고 팝오버로. 행 안 중첩 그룹이 2단계를 넘지 않는지 감사.

### 2.7 Bartender 6 · Ice — 메뉴 막대 정리

확인한 사실(2026-05 리뷰 2건)
- 세 구역: 보임 / 숨김 / 항상 숨김. 드래그로 옮긴다. 시스템 항목도 다룬다.
- **Groups**: 관련 아이콘 여러 개를 메뉴 막대 항목 하나로 묶는다(예: 네트워크, 디스크).
- **Presets**: 상황별 배치 저장(회사/집). **Triggers**: 배터리 잔량, 앱 실행, Wi-Fi, 위치, 시간, 스크립트 조건으로 아이콘을 보이거나 Preset을 바꾼다.
- **메뉴 막대 검색** 단축키: 클릭 없이 숨은 항목까지 찾는다.
- Bartender Bar: 숨은 항목을 메뉴 막대 아래 두 번째 줄에 띄운다.

AOM에 옮길 것
- **R-70** 메뉴 막대 검색: 런처에서 "메뉴 막대 항목" 범위로 숨은 아이콘을 찾아 클릭하게 한다(새 창 없이 기존 런처 재사용).
- **R-71** Trigger는 "배터리 n % 미만일 때 배터리 아이콘 표시" 같은 **한 문장 규칙**만 먼저. Preset·스크립트 조건은 범위 밖(§5).

### 2.8 iStat Menus 7 — 숫자를 많이 보여 주면서 가볍게

확인한 사실(공식 버전 기록)
- Combined 모드: 여러 항목을 메뉴 막대 하나로 합치고, **메뉴 막대에 보일 것과 펼친 메뉴에 보일 것을 따로** 고른다. 둘 다도 가능.
- 기록 그래프 범위: 10분, 1·3·6·12시간, 1·3·7·14·28일.
- 기본 테마가 macOS 강조색을 주 색으로 쓴다. 메뉴 막대 간격 줄이기 옵션.
- 같은 항목 기준 CPU 사용이 6 대비 최대 1/5.

AOM에 옮길 것
- **R-80** System Tools 차트의 기간 선택지를 위 단계와 맞춘다(10분부터 28일까지). 측정하지 않은 구간은 선을 끊는 기존 규칙 유지.
- **R-81** 메뉴 막대 패널의 도구 행마다 "패널에 보임 / 메뉴 막대에도 보임"을 따로 고를 수 있는지 검토.

### 2.9 Hazel — 규칙이 왜 맞고 왜 안 맞는지

확인한 사실(공식 매뉴얼)
- Preview Rule(⌥⌘P): 감시 폴더의 파일 하나를 고르면, **조건마다 ✓(맞음)/✗(안 맞음)/오류/평가 불가** 배지. 맨 위에 "Rule matches / does not match".
- 배지를 누르면 그 조건이 비교한 **실제 속성값** 팝오버. 팝오버를 떼어 놓고 규칙을 고치면 실시간으로 바뀐다. 동작은 실행하지 않는다. 꺼진 규칙도 미리보기 된다.
- Rule Status 창: 폴더의 모든 파일과 어떤 규칙에 언제 맞았는지, 오류가 났으면 오류 내용. Space로 Quick Look.

AOM에 옮길 것
- **R-90** Folder Rules 편집기의 "맞는 항목" 목록에서 파일을 고르면 If 줄의 조건마다 ✓/✗와 실제 값을 보인다(현재는 맞는 항목 목록까지만 규칙에 적혀 있음). 실행은 하지 않는다는 문구를 같은 줄에.
- **R-91** "처리 기록"에 날짜와 오류 문장을 같이 보여 준다. 오류는 색이 아니라 글로.

### 2.10 Timing — 시간 기록을 훑고 고치기

확인한 사실(공식 도움말)
- 타임라인에 마우스를 올리면 **그 시각에 쓰던 문서·웹사이트**를 겹쳐 보여 준다.
- 타임라인을 **끌어서 범위를 고르면** 옆 목록이 그 범위로 좁혀진다. "+" 버튼으로 구간 전체를 한 번에 기록으로 만든다.
- 목록 항목을 프로젝트로 드래그하면 배정, ⌥를 누르고 드래그하면 **앞으로도 자동 배정하는 규칙**이 생긴다.
- 목록 보기: 프로젝트별 / 범주별 카드(웹사이트·앱·경로·키워드) / 시간순.

AOM에 옮길 것
- **R-100** Activity 차트: 막대 hover에 그 시간의 주된 항목을 툴팁으로, 끌어서 여러 시간을 고르면 이벤트 로그가 그 범위로 좁혀진다(지금은 한 시간 단위 선택과 ←/→).
- **R-101** "이렇게 처리한 것을 규칙으로 만들기"를 수정 행동 바로 옆에 둔다. Clipboard·Folder Rules·Automation에서 같은 문구를 쓴다.

### 2.11 CleanMyMac 5 — 정리 앱의 안심 장치

확인한 사실(MacPaw 지원 문서 2026-10, Macworld)
- Smart Care: 스캔 → 결과가 **모듈별 타일**(지울 수 있는 용량, 위협 수, 유지보수 작업 수, 업데이트 수, 중복 파일 수) → 타일 왼쪽 위 체크박스로 제외 → **Review**로 세부 선택 → Run.
- 4.x에서는 긴 파일 목록을 던져 줘서 사용자가 헷갈렸다 → 5.0에서 타일 요약으로 바꿨다(리뷰 기사 평).
- 설정에서 끈 모듈도 결과에 **흐리게 남고 Enable 버튼**이 있다(어디서 껐는지 찾게 하지 않음).
- 우클릭 → **무시 목록에 추가**. 설정에서 다시 뺄 수 있다.
- "사용자 파일은 고르지 않는 한 지우지 않는다"를 결과 화면에 적는다.

AOM에 옮길 것
- **R-110** Free Up Space에 무시 목록 추가(현재 코드 검색 결과 없음). 우클릭 "다시 보여주지 않기" → 설정에 목록과 되돌리기.
- **R-111** 스캔 결과를 범주별 요약 타일 + Review로. "Caches는 검토 후 휴지통, 영구 삭제 없음" 기존 규칙은 그대로.
- **R-112** 꺼 둔 범주도 결과에 흐리게 남기고 그 자리에 켜기 버튼.

### 2.12 집중 타이머 — Flow, Structured

확인한 사실
- Flow(공식 문서): 메뉴 막대 앱, 남은 시간이 아이콘에. **시간을 길게 눌러 현재 구간 길이를 바로 바꾼다.** 타이머 시작 시 창 숨김, 휴식 때 전체 화면, 작은 Mini 창, 휴식 중 아이콘 색 변경.
- Structured(2025-06 개편): 작업 아이콘이 **차오르는 시각적 타이머**, 초 단위 숨기기 옵션("초가 바뀌는 게 산만하다"는 요청이 반영됨).

AOM에 옮길 것
- **R-120** Focus 세션의 큰 숫자에서 초를 숨기는 옵션(코드에 showSeconds 계열 흔적 있음 → 위치·기본값만 확인).
- **R-121** 남은 시간 숫자를 길게 누르거나 스크롤해 그 자리에서 길이 조절. 별도 설정 화면으로 보내지 않는다.
- **R-122** 메뉴 막대 아이콘에 진행률(원형 채움). 숫자 대신 모양으로도 남은 양을 알 수 있게.

### 2.13 창 배치 — macOS 기본, Loop, Moom

확인한 사실
- macOS 기본 타일링: 가장자리로 끌기, 초록 버튼 hover 메뉴. 하지만 3분할 없음, 배치 저장 없음, 실수로 걸리기 쉽다(2026-08 비교 글).
- Loop: 트리거 키를 누른 채 커서를 움직이면 원형 메뉴, **적용 전 테두리 미리보기**, 놓으면 적용.
- Moom: 저장한 배치를 **디스플레이가 연결·분리될 때 자동 재적용**. "앞에 있는 창 순서 / 가까운 창" 기준으로 칸을 채우는 모드.

AOM에 옮길 것
- **R-130** 단축키·드래그 모두 적용 전 미리보기 테두리(이미 있다면 키보드 경로에도 있는지 확인).
- **R-131** 영역 세트를 디스플레이 구성(내장만 / 외장 연결)에 묶어 연결 시 자동 전환. 바꿨다는 사실을 토스트 한 줄로.

### 2.14 파일 선반 — Dropover, Yoink

확인한 사실
- Dropover: **드래그 중 포인터를 살짝 흔들면** 바로 옆에 선반. 노치에 떨어뜨리기, 메뉴 막대 아이콘에 떨어뜨리기, 단축키, 폴더 감시(새 파일이 오면 선반 등장). ⌥를 누르면 **최근 동작 5개 다시 실행**. 흔들기 민감도, 앱별 제외.
- Yoink: 드래그하면 화면 가장자리에 선반. 무시할 앱 목록.

AOM에 옮길 것
- **R-140** Drop Shelf 열기 방법을 설정 한 곳에 모으고(흔들기·단축키·메뉴 막대), 흔들기 민감도와 앱별 제외를 둔다(코드에 Shake 흔적 있음 → 설정 노출 여부 확인).
- **R-141** 선반에서 ⌥ = 최근 동작 다시 실행.

### 2.15 PopClip — 텍스트 선택 막대

확인한 사실: 어느 앱에서든 텍스트를 고르면 막대가 뜬다. 확장을 최대 25개, 드래그로 순서 변경. 맞춤법 제안, 입력 칸에서는 붙여넣기.

AOM에 옮길 것
- **R-150** Text Actions 동작 순서를 미리보기 무대에서 직접 드래그로 바꾼다(목록 화면과 이중 관리 금지).

### 2.16 Apple Shortcuts — 흐름 편집기

확인한 사실(Apple 지원 문서)
- 앞 동작의 결과가 **파란 알약 토큰(Magic Variable)**으로 다음 동작 칸에 들어간다. 토큰에 만든 동작의 아이콘이 붙는다. 토큰을 누르면 형식·세부 값을 바꾼다.
- If는 If / Otherwise / End If 세 표식. If를 넣으면 **바로 앞 동작의 결과가 입력으로 자동 지정**된다. 조건은 입력 종류에 따라 바뀐다(텍스트: 포함, 숫자: 보다 큼 등). 여러 조건은 Any/All.

AOM에 옮길 것
- **R-160** Automation 단계의 입력 칸에 앞 단계 결과를 토큰(아이콘 + 이름)으로 넣는다. 새 If 단계는 바로 앞 결과를 입력으로 미리 채운다.
- **R-161** 조건 선택지를 입력 종류에 맞춰 줄인다(Hick의 법칙, §3.2).

### 2.17 Things 3 — 차분함과 애니메이션의 기준

확인한 사실(개발사 인터뷰 2017, 2026-08 팟캐스트)
- 목표: 사용자의 내용을 가장 눈에 띄는 곳에, 분명한 구조로, 불필요한 장식 없이.
- "모든 기능이 손 닿는 곳에 있지만, 쓰기 전에는 보이지 않는다." 인터페이스가 길을 막지 않는다.
- 애니메이션은 정보 전달과 조작 논리를 위한 것. **검증법: 개발 중 계속 써 보고 금방 지루해지면 필요 없는 것.**
- 할 일을 펼칠 때 펼침, 그림자 등장 같은 요소마다 다른 곡선과 속도를 따로 맞췄다.
- 겉보기에 단순한 기능 하나 뒤에 시안이 50개 넘게 있다. 전체에 안 맞으면 좋은 기능이어도 뺀다.

AOM에 옮길 것
- **R-170** 애니메이션 감사 기준으로 "일주일 써 보고 지루하면 뺀다"를 `DESIGN.md`에 넣는다.
- **R-171** 패널이 열릴 때 크기 변화와 그림자를 같은 곡선 하나로 묶지 말고, 그림자를 살짝 늦게(Reduce Motion에서는 둘 다 crossfade).

---

## 3. 일반 원칙: 근거 자료

### 3.1 빈 상태 (NN/g, 2021)
1. **상태를 알린다**: 로딩 중인지, 오류인지, 정말 없는지 구분한다. 특히 **처리가 끝나기 전에 "항목 없음"을 띄웠다가 나중에 내용으로 바꾸는 것은 최악**이라고 명시한다. 사용자가 그 문구를 보고 떠나 버린다.
2. **배울 단서를 준다**: 첫 실행 튜토리얼보다, 그 자리에서 무엇이 여기에 나타나는지와 어떻게 채우는지를 알려 주는 편이 기억에 남는다.
3. **바로 가는 길을 준다**: 설명만 하지 말고 그 일을 시작하는 버튼을 그 자리에.

AOM 규칙("빈 상태는 초대, 한 문장 + 주 동작 하나")과 방향이 같다. 빠진 것은 1번의 **"아직 모름"과 "없음"의 구분**이다 → **R-180**.

### 3.2 Laws of UX (crawl4ai로 lawsofux.com 수집)
AOM 결정에 바로 쓰는 것만:
- **Doherty Threshold**: 사람과 컴퓨터가 서로 기다리지 않는 속도는 400 ms 미만. Superhuman의 100 ms와 함께 R-31 예산 근거.
- **Fitts의 법칙**: 대상까지 거리와 크기. 8.4의 큰 버튼 근거와 같다. 주 동작은 커서가 이미 있는 곳 가까이.
- **Hick의 법칙 / Choice Overload**: 선택지 수와 복잡도에 비례해 결정 시간이 는다 → R-161, 툴바 동작 수 제한.
- **Jakob의 법칙**: 사람들은 다른 앱에서 익힌 방식을 기대한다 → §1의 시스템 기본값 우선 근거.
- **Tesler의 법칙**: 줄일 수 없는 복잡도는 누군가 떠안는다. 사용자에게 넘기지 말고 앱이 떠안는다(예: SoundSource 자동 앱 목록).
- **Peak-End Rule**: 경험은 정점과 끝으로 기억된다 → 정리·캡처·집중 세션의 **끝 화면**(결과 요약)을 신경 쓴다.
- **Zeigarnik 효과**: 끝나지 않은 일이 더 기억된다 → Workspace의 "이어서 하기"가 첫 화면에 있어야 하는 근거.

### 3.3 권한 온보딩 (공개 저장소 3곳의 구현 비교)
공통 패턴:
- 권한을 한 화면에 하나씩, **Required / Optional**을 이름 옆에 적는다. 이유는 한 문장으로("화면을 녹화하지 않는다, 시스템 오디오가 이 권한 안에 묶여 있을 뿐").
- 버튼은 **정확한 시스템 설정 패널**로 바로 연다. 이미 패널을 열어 달라고 한 사람에게 시스템 확인창을 또 띄우지 않는다.
- 사용자가 설정에서 돌아오면 **상태가 저절로 ✓로 바뀐다**(1초 폴링 또는 창 포커스 시 재확인).
- Screen Recording은 같은 프로세스에선 반영이 안 되는 경우가 있어 **"다시 실행" 버튼**과, 재실행 후 같은 단계로 돌아오는 장치를 둔다.
- 첫 실행 이후에도 메뉴에서 다시 열 수 있다. Optional을 건너뛰어도 아무것도 막히지 않는다.
- 주의: `AXIsProcessTrustedWithOptions`의 시스템 알림은 실행 한 번에 한 번만 뜬다.

→ **R-190** AOM 권한 화면을 위 체크리스트로 대조(코드에 Onboarding/Welcome 파일 10개 존재 → 새로 만들기보다 감사).

### 3.4 hover 강조: 두 자료가 부딪히는 지점
- Raycast v2: "macOS에서 버튼과 목록 항목은 웹처럼 hover에 강조되지 않는다" → 대부분 hover 강조를 뺐다.
- AOM `DESIGN.md` 규칙 6: 행 hover 5 % fill, 객체는 hover에 그림자.
- macOS 기본 앱(Finder 목록, Mail, 시스템 설정 사이드바)은 목록 행에 hover 강조가 없다. 반면 툴바 버튼·카드형 객체는 hover 반응이 있는 경우가 있다.

→ **R-13** 제안: **목록 행과 설정 행의 hover fill은 뺀다**(선택 fill만). 카드형 객체(클립, 캡처, 타일)와 직접 만든 버튼의 hover·press 반응은 유지한다(8.4 "누르면 반응"과 충돌하지 않음). 적용 전에 사용자 확인 필요: 7.x에서 hover를 넣은 이유가 "눌러지는 것인지 모르겠다"였다면 행에도 남겨야 한다.

---

## 4. 요구사항 목록

| ID | 우선 | 대상 | 요구 | 완료 기준 |
|---|---|---|---|---|
| R-01 | P0 | 사이드바, `DESIGN.md` | macOS 27에서는 사이드바 아이콘을 시스템이 칠하게 둔다(강조색). 직접 그린 색 타일·회색 강제 제거. macOS 26 이하는 지금 규칙 유지. `DESIGN.md` 규칙 8을 "시스템 기본을 따른다"로 고친다 | macOS 27 라이트·다크 스냅샷에서 사이드바 아이콘이 Finder·메일과 같은 방식으로 칠해짐. 강조색을 바꾸면 같이 바뀜 |
| R-02 | P0 | 직접 그린 glass 3곳 | Liquid Glass 슬라이더(매우 투명~tint), Reduce Transparency, Increase Contrast 각각에서 글씨 대비 4.5:1 | 3가지 설정 × 라이트·다크 스냅샷, 대비 측정 표 |
| R-03 | P0 | 창 모서리에 닿는 요소 | macOS 27 창 반경 변경에 맞춰 `containerConcentric`(AppKit `cornerConfiguration`) 또는 SwiftUI 대응 사용. 고정 14 pt는 창 안쪽 객체에만 | 창 네 모서리 근처 요소를 확대 스냅샷으로 비교 |
| R-04 | P1 | 직접 만든 ButtonStyle | macOS 27에서는 glass 버튼에 시스템 bounce 효과를 쓰고 직접 만든 97 % dip은 macOS 26 이하용으로. 목록·카드에는 쓰지 않음 | 8.4의 ButtonStyle 11개 표에 "27: 시스템 효과 / 26: dip" 열 추가 |
| R-10 | P1 | 런처 footer | 실행 결과·진행 토스트를 footer 왼쪽에 | 동작 실행 후 별도 HUD 없이 footer에 결과 문장 |
| R-11 | P1 | 런처 ⌘K | 패널 안에서 단축키 녹화·별칭 지정, 충돌 대상 표시 | 설정 창을 열지 않고 지정 가능, 충돌 시 대상 이름 표시 |
| R-12 | P2 | 런처 | ⌘↵, ⌥↵ = 2·3번째 동작, footer 키캡 | 키 테스트 |
| R-13 | P1(확인 후) | 행 hover | 목록·설정 행 hover fill 제거, 객체·버튼은 유지 | 사용자 확인 → 스냅샷 전후 |
| R-20 | P1 | 13개 페이지 헤더 | 헤더 슬롯 표준화, 같은 종류 동작은 같은 자리 | 페이지 × 슬롯 대조표 |
| R-21 | P2 | 전체 | 구분선 감사, fill과 겹치는 구분선 제거 | 페이지별 구분선 수 전후 |
| R-22 | P2 | 디버그 메뉴, CI | 토큰 조절기 + 스냅샷 CI 입력값 | 값 하나 바꿔 스냅샷 한 벌 생성 |
| R-30 | P2 | 토스트 | 마우스로 실행한 동작의 단축키를 토스트 끝에(하루 3회 제한) | 동작 3개에서 확인 |
| R-31 | P1 | 성능 | 첫 프레임 100 ms 예산(페이지 전환·런처 입력·클립 선택), signpost 측정 | n≥20 중앙값·신뢰구간 보고 |
| R-32 | P2 | 메인 창 ⌘K | 닫으면 직전 포커스 복귀 | UI 테스트 |
| R-40 | P1 | Clipboard·런처 검색 | 입력 중 필터 제안 → 검색창 토큰. `app:` `type:` 입력도 같은 범위로 | 토큰 추가·삭제·조합이 키보드만으로 가능 |
| R-41 | P1 | 런처·Clipboard | Return 두 단계 규칙과 한글 조합 규칙 충돌 없음 | 한글 조합 중 Return 테스트 케이스 |
| R-42 | P2 | 빈 결과 문구 | 분류 이유 한 줄 | 문구 검토 |
| R-50 | P1 | Capture 오버레이 | 자동 닫힘 동작 선택, 방금 닫은 캡처 다시 열기 노출 | 메뉴 막대 패널에서 1클릭 복원 |
| R-51 | P2 | Capture 주석 | 캔버스 자동 확장, Counter 재번호 | 테스트로 고정 |
| R-60 | P1 | Audio | 앱 목록 = 소리 나는 앱 + 최근 60초(테두리 미터) + 즐겨찾기, 설정 기억 | 테스트 |
| R-61 | P1 | 메뉴 막대 아이콘·Sound 카드 | 볼륨·음소거 상태가 아이콘에 보임 | 스냅샷 |
| R-62 | P2 | Audio 고급 | EQ 등은 팝오버, 중첩 2단계 이하 | 감사 표 |
| R-70 | P1 | 런처 | "메뉴 막대 항목" 범위 검색 → 클릭 | 숨은 항목도 검색·실행 |
| R-71 | P2 | Menu Bar | 한 문장 Trigger(배터리·앱 실행·Wi-Fi) | 3가지 조건 동작 |
| R-80 | P2 | System Tools | 기간 10분~28일 | 기간 메뉴 |
| R-81 | P2 | 메뉴 막대 패널 | 패널 표시와 메뉴 막대 표시를 따로 선택 | 설정 확인 |
| R-90 | P1 | Folder Rules | 파일 선택 → 조건별 ✓/✗ + 실제 값, 실행 안 함 문구 | 조건 3개 규칙으로 확인 |
| R-91 | P2 | Folder Rules | 처리 기록에 날짜·오류 문장 | 스냅샷 |
| R-100 | P1 | Activity | 막대 hover 툴팁, 드래그 범위 선택 → 로그 필터 | 키보드 대체 경로(⇧←/→) 포함 |
| R-101 | P2 | Clipboard·Folder Rules·Automation | "이 처리를 규칙으로 만들기" 같은 문구, 같은 위치 | 3개 페이지 대조 |
| R-110 | P1 | Free Up Space | 무시 목록(우클릭 추가, 설정에서 되돌리기) | 추가 → 재스캔 시 제외 → 되돌리기 |
| R-111 | P1 | Free Up Space | 범주 요약 타일 + Review + 실행 | 스냅샷 |
| R-112 | P2 | Free Up Space | 꺼 둔 범주 흐리게 + 켜기 버튼 | 스냅샷 |
| R-120 | P2 | Focus | 초 숨기기 옵션 위치·기본값 확인 | 설정 확인 |
| R-121 | P1 | Focus | 남은 시간 길게 누르기·스크롤로 길이 조절 | 동작 확인 |
| R-122 | P2 | Focus 메뉴 막대 | 원형 진행률 | 스냅샷 |
| R-130 | P1 | Window Tiling | 키보드 경로에도 적용 전 미리보기 | 동작 확인 |
| R-131 | P1 | Window Tiling | 디스플레이 구성별 영역 세트 자동 전환 + 토스트 | 외장 모니터 연결·분리 |
| R-140 | P2 | Drop Shelf | 열기 방법 한 곳, 흔들기 민감도, 앱별 제외 | 설정 확인 |
| R-141 | P2 | Drop Shelf | ⌥ = 최근 동작 다시 실행 | 동작 확인 |
| R-150 | P2 | Text Actions | 미리보기 무대에서 드래그로 순서 변경 | 동작 확인 |
| R-160 | P1 | Automation | 앞 단계 결과 토큰, If 입력 자동 지정 | 3단계 흐름으로 확인 |
| R-161 | P2 | Automation | 입력 종류별 조건 선택지 | 감사 |
| R-170 | P2 | `DESIGN.md` | 애니메이션 기준 "써 보고 지루하면 뺀다" | 문서 반영 |
| R-171 | P2 | 패널 애니메이션 | 크기·그림자 곡선 분리, Reduce Motion은 crossfade | 녹화 비교 |
| R-180 | P1 | 모든 빈 상태 | "아직 확인 중"과 "없음" 구분. 처리 중에는 "없음" 금지 | 느린 스캔 상황 스냅샷 |
| R-190 | P1 | 권한 화면 | §3.3 체크리스트 대조 | 체크리스트 표 |
| R-191 | **P0** | 권한·Audio AirPlay | macOS 27.3의 새 앱 보호 권한과 AirPlay 권한 분리에 대응. 거부 시 재시도 + Relaunch 경로 | 27.3 머신에서 첫 실행·AirPlay 출력 확인 |
| R-192 | P1 | Menu Bar 지도, 메뉴 막대 검색 | Screen Recording 없으면 앱 아이콘으로 대체 표시 + 한 줄 안내 | 권한 끈 상태 스냅샷 |
| R-210 | P2 | 설정 > 단축키 | 자주 쓰는 동작에 단축키 제안, 한 번에 추가·닫기 | 사용 기록 있는 계정으로 확인 |
| R-211 | P2 | 체크리스트형 화면(정리 결과, 가져오기) | Tab 이동, Space 토글, ⌘↩ 실행 | 키보드만으로 완료 |
| R-220 | P2 | Capture 영역 선택 | 화살표 1px, ⇧ 10px 미세 이동 | 동작 확인 |
| R-221 | P2 | Capture 오버레이 | 모두 저장·모두 닫기, 최신 표시 | 동작 확인 |
| R-222 | P2 | Capture 오버레이·주석 | ⌥ 복사 = 창 유지 | 동작 확인 |
| R-230 | P2 | Audio 앱 행 | Timed Mute 30초·1분·2분 + fade-in | 동작 확인 |
| R-231 | P1 | Audio 출력 | 기기가 사라질 때 다음 기기 순서를 사용자가 지정 | 블루투스 해제 시나리오 |
| R-232 | P2 | AOM 메뉴 막대 아이콘 | Control-클릭 = 표준 메뉴 | 동작 확인 |
| R-240 | P1 | Clipboard 검색 | 결과에서 "기록에서 보기"(앞뒤 맥락) | 동작 확인 |
| R-241 | P2 | Paste Stack | 순서 끌기, 전체 붙여넣기, Undo | 동작 확인 |
| R-242 | P1 | Clipboard 고정 항목 | Touch ID 잠금, 잠긴 항목은 검색·런처·MCP에서 제외 | MCP search로 잠긴 항목이 안 나오는지 확인 |

권장 순서: **R-191(macOS 27.3 권한) → R-01~R-03(macOS 27 정합)** → R-180·R-190(신뢰) → R-90·R-110·R-60(실수 줄이기) → R-10·R-11·R-40(키보드 흐름) → 나머지.

---

## 5. 하지 않을 것

| 항목 | 이유 |
|---|---|
| 앱 외형 복제(Paste 하단 띠, CleanShot 오버레이 모양, Raycast 아이콘 세트) | 동작 규칙만 가져온다. `DESIGN.md` "Calm canvas" 원칙 |
| Bartender식 Preset·스크립트 Trigger 전체 | 상태 조합이 폭발해 테스트 비용이 큼. 한 문장 Trigger만(R-71) |
| Superhuman식 "다음 항목을 안 보이게" | 메일처럼 하나씩 처리하는 흐름이 아니다. AOM은 훑어보는 화면이 많다 |
| 웹뷰 기반 UI(Raycast v2) | 참고한 것은 "네이티브처럼 행동" 규칙뿐. AOM은 이미 네이티브 |
| Linear식 사용자 테마 생성기 | 시스템 강조색 + 대비 설정으로 충분. 내부 조절기(R-22)만 |
| 게임화(Superhuman Inbox Zero 이미지 등) | 유틸리티에 맞지 않음. 끝 화면은 결과 요약까지만(Peak-End) |

---

## 6. 크롤링으로 추가 확인한 최신 자료 (2026-09 ~ 2026-12)

검색 엔진은 요약 몇 줄만 돌려주기 때문에, 변경 기록과 매뉴얼은 crawl4ai로 페이지를 직접 렌더링해 읽었다. 아래는 그렇게 해서만 나온 사실이다.

### 6.1 Raycast 변경 기록 (v2.x, 최신 v2.17 = 2026-12-15)

| 확인한 변경 | 의미 | AOM 요구 |
|---|---|---|
| 단축키 녹화기가 **다른 앱에서 쓰는 조합이면 경고** | 충돌을 저장 후가 아니라 누르는 순간 알림 | R-11에 포함 |
| **Suggested Hotkeys**: 자주 쓰는 명령에 단축키를 제안, 한 번에 추가하거나 섹션째 닫기 | 단축키를 배우게 하는 Superhuman 방식의 다른 형태 | **R-210** |
| ⌘를 누르고 있으면 compact 창 즐겨찾기에 **번호 힌트** | 8.0 벤치마크의 Homerow·Shortcat 판단과 같은 방향 | 이미 계획과 일치 |
| 백그라운드에서 새로 고치는 명령은 끝날 때까지 **"Refreshing…" 토스트** | 진행 중인지 끝났는지 구분 | R-180에 포함 |
| **Clipboard History의 빈 상태가 불러오는 동안 깜빡이던 문제를 고침** | NN/g가 경고한 "로딩 중 '없음'"을 실제 버그로 다룸 | R-180의 근거 |
| 웹사이트 차단 등 기능이 꺼져 있으면 **설정에 이유를 적음**, 확장 전체를 끌 때는 확인 | 비활성 상태 + 이유 | R-112와 같은 원칙 |
| Import 화면: Tab으로 범주 이동, Space로 켜고 끄기, ⌘↩로 실행 | 체크리스트형 폼을 키보드만으로 | **R-211** |
| 빈 Snippets 목록에서 macOS 텍스트 대치·Alfred에서 **바로 가져오기** | 빈 상태 = 바로 가는 길 | R-180 예시 |
| 권한을 거부당하면 재시도하고 설정 > About에 **Relaunch** 제공. macOS 27.3의 새 **앱 보호 권한**을 안내 | 권한 실패 복구 경로 | **R-191** |
| Dictation 시작 화면이 **권한·단축키 설정·첫 시도를 한 화면**에서 | 권한 온보딩을 첫 성공 경험까지 묶음 | R-190에 포함 |
| 실패한 위젯의 상태줄에 hover하면 **전체 오류를 툴팁**으로 | 짧게 보이고 길게 읽을 수 있음 | R-91과 같은 원칙 |
| 액션 패널·드롭다운이 화면 가장자리에서 잘리던 문제 수정, 창 배치 grid가 **디스플레이 비율에 맞춰** 그려짐 | 다중 디스플레이 품질 | R-130에 포함 |
| 설정 페이지마다 튜토리얼 영상, 명령에 Watch Video 동작 | 도움말을 기능 옆에 | 범위 밖(§5) |

### 6.2 CleanShot X 변경 기록 (4.x ~ 5.0.5, 최신 2026-12-10)

- 5.0.3: Capture Area에서 **화살표 키로 커서를 1px씩** 움직인다. Capture Area·Self-Timer·Magnifier UI를 새로 그림.
- Annotate·Quick Access에서 **⌥를 누른 채 복사하면 창을 닫지 않고** 복사.
- Quick Access Overlay에 **가장 최근 캡처 표시**(작은 표시), 여러 개를 하나씩 닫을 때 동작 개선, **모두 저장 / 모두 닫기** 전역 단축키, 자동 저장을 켠 경우 오버레이에 휴지통 버튼.
- Capture History: 필터, 개별 삭제, 여러 개 한 번에 복원, 더블클릭으로 Annotate, 기록 비우기, 외부에서 연 파일도 기록에 포함.
- Annotate: Space를 누른 채 캔버스 이동, Shift로 축 고정, ⌘D 복제, 배경색 버튼에 **접근성 툴팁**, 스크롤 캡처가 너무 길면 경고.
- 5.0: Studio Mode(녹화 편집), 설정 화면 전면 재설계.

→ **R-220** Capture 영역 선택에서 화살표 키 미세 이동(⇧ = 10px). **R-221** 오버레이 여러 개일 때 "모두 저장 / 모두 닫기"와 최신 표시. **R-222** ⌥ 복사 = 창 유지.

### 6.3 SoundSource 6 매뉴얼

- **Timed Mute**: 앱을 30초·1분·2분 음소거한 뒤 **서서히 다시 켠다**(광고 소리 끄기용).
- **Quick Configs**: 기기 선택·볼륨·효과·앱별 설정·즐겨찾기를 통째로 저장하고 한 번에 전환. 메인 창 오른쪽 아래 버튼, 저장은 ⇧⌘S.
- **Output Groups**: 여러 출력으로 동시에. **Preferred Device Order**: 기기가 사라지면 다음에 쓸 기기를 사용자가 정한 순서로.
- **설정 잠금**: 실수로 바뀌지 않게 잠근다.
- 메뉴 막대 아이콘: 기본 출력 볼륨을 대략 표시. **Control-클릭하면 표준 드롭다운 메뉴**(창을 열지 않고 빠른 조작).
- Permissions 창: 권한마다 **[Required] / [Optional]** 표시, 없으면 무엇이 안 되는지 문장으로(예: AirPlay 권한이 없으면 기기 선택지에 AirPlay가 안 보임). macOS 27.3에서 AirPlay 권한이 갈라져 Helper 앱이 필요해짐.

→ **R-230** Audio 앱 행 메뉴에 Timed Mute(30초·1분·2분, 끝나면 fade-in). **R-231** 출력 기기가 사라질 때의 다음 기기 순서를 사용자가 정한다. **R-232** AOM 메뉴 막대 아이콘 Control-클릭 = 표준 메뉴(패널 대신). **R-191** macOS 27.3 AirPlay 경로 점검(AOM Audio에 AirPlay·HomePod 경로가 있으므로 직접 영향).

### 6.4 Bartender 7 (macOS 27 "Golden Gate"용) · Ice README

- **Command Bar**: 키보드로 메뉴 막대 항목을 찾아 실행, 같은 창에서 클립보드 기록도 검색.
- **Screen Recording 없이도 동작**: 권한이 없으면 항목의 실제 그림 대신 앱 아이콘을 보여 준다.
- **마우스를 전혀 건드리지 않고** 동작(커서를 옮겨 클릭을 흉내 내지 않음).
- Triggers 예시: 전원이 빠지면 배터리 표시, 공용 Wi-Fi면 VPN 표시, 회의 중이면 마이크 표시. 화면에 "Power disconnected — showing Battery"처럼 **왜 나타났는지 한 줄**로 알림.
- 노치에 가려질 항목은 자동으로 숨기고, 클릭·단축키로 다시 보이거나 Bartender Bar로 옮김.
- Ice(오픈소스, GPL — 코드 참고 금지, 기능 목록만): 메뉴 막대 빈 곳 클릭·스크롤·hover로 숨은 항목 보이기, 자동 다시 숨김, 겹치는 앱 메뉴 숨기기, 항목 간격 조절, 프로필, 그룹, 조건부 표시.

→ **R-192** Menu Bar 지도와 런처 메뉴 막대 검색(R-70)이 Screen Recording 없이도 앱 아이콘으로 동작한다. 권한이 없다는 사실은 지도 위 한 줄로. **R-71** Trigger가 작동하면 "전원 분리됨 — 배터리 표시"처럼 이유를 한 줄로.

### 6.5 Paste 업데이트 기록 (2025-11 ~ 2026-12)

- **Locked Pinboards**(2026-12-15): 핀보드를 잠그고 Touch ID·암호로 연다. 잠긴 항목은 **기록과 검색에서 빠진다**. 잠긴 화면은 흐린 카드 + 가운데 Touch ID 버튼.
- **Paste Stack 개편**(2026-11): 행을 끌어 붙여넣기 순서 변경, 더블클릭으로 순서 건너뛰고 붙여넣기, **Paste All(⌃⌥⌘V)**, 붙여넣었거나 지운 항목을 Undo로 되살림, 이미 복사한 항목을 골라 ⇧⌘C로 스택 시작.
- **Intelligent Clipboard**(2026-09): Apple Intelligence로 지금 화면에 맞는 다음 붙여넣기 후보를 제안. 기록 보기와 "제안" 보기를 전환하는 방식이라 기록은 그대로. 화면을 읽는 동안만 권한 사용, 설정에서 끔.
- **Jump to History**(2026-04): 검색 결과에서 그 항목이 **원래 있던 자리(기록·핀보드)로 이동**해 앞뒤 맥락과 함께 본다.
- Pinboard Filters(2026-03), Power Search(2025-12: 필터·이미지 속 글자·제안), Paste MCP(2026-06: 로컬 MCP로 AI 도구가 기록 검색). 2026 App Store Awards Mac 부문 최종 후보.

→ **R-240** Clipboard 검색 결과에서 "기록에서 보기"(앞뒤 항목과 함께). **R-241** Paste Stack이 있다면 순서 끌기·전체 붙여넣기·Undo를 점검(코드에 PasteStack 25곳). **R-242** 민감한 고정 항목 잠금(Touch ID) — 잠긴 항목은 검색·런처·MCP 결과에서 제외. AOM은 이미 MCP 서버로 클립보드를 노출하므로(“Items that look like secrets are never returned”) 잠금과 MCP 제외를 같은 규칙으로 묶는다.

---

## 7. 출처

플랫폼
- [WWDC26 Keynote](https://developer.apple.com/videos/play/wwdc2026/101/) · [Platforms State of the Union](https://developer.apple.com/videos/play/wwdc2026/102/) · [Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/)
- [MacRumors: macOS 27 Liquid Glass 변경 정리](https://www.macrumors.com/2026/06/09/macos-golden-gate-liquid-glass/)
- [WWDC25 Build an AppKit app with the new design](https://developer.apple.com/videos/play/wwdc2025/310/) · [Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/)
- [HIG Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)

앱
- Raycast: [A fresh look and feel](https://www.raycast.com/blog/a-fresh-look-and-feel) · [Launch Week Summary](https://www.raycast.com/blog/launch-week-summary) · [Action Panel](https://manual.raycast.com/action-panel) · [Keyboard Shortcuts](https://manual.raycast.com/keyboard-shortcuts) · [Technical deep dive into the new Raycast](https://www.raycast.com/blog/a-technical-deep-dive-into-the-new-raycast)
- Linear: [A calmer interface (2026-03)](https://linear.app/now/behind-the-latest-design-refresh) · [UI refresh changelog](https://linear.app/changelog/2026-03-12-ui-refresh) · [How we redesigned the Linear UI part II](https://linear.app/now/how-we-redesigned-the-linear-ui)
- Superhuman: [Built for speed](https://blog.superhuman.com/superhuman-is-built-for-speed/) · [Designing for flow](https://blog.superhuman.com/how-to-design-for-flow/) · [Command palette](https://blog.superhuman.com/how-to-build-a-remarkable-command-palette/)
- Paste: [Paste on Mac](https://pasteapp.io/help/paste-on-mac) · [Search and filters](https://pasteapp.io/help/search-and-filters) · [Keyboard shortcuts](https://pasteapp.io/help/keyboard-shortcuts)
- CleanShot X: [Features](https://cleanshot.com/features) · [Podfeet 리뷰](https://www.podfeet.com/blog/2022/04/cleanshot-x/) · [Macworld 리뷰](https://www.macworld.com/article/617854/cleanshot-x-review.html)
- SoundSource: [The Design of SoundSource 5](https://weblog.rogueamoeba.com/2020/08/31/the-design-of-soundsource-5/) · [SoundSource 5 출시 글](https://weblog.rogueamoeba.com/2020/08/05/soundsource-5-is-sound-control-reimagined/) · [Per-App 매뉴얼](https://rogueamoeba.com/support/manuals/legacy/soundsource5/?page=controls-applications)
- Bartender·Ice: [Bartender 6 리뷰(2026-05)](https://thesweetbits.com/tools/bartender-review/) · [Brett Terpstra 리뷰](https://brettterpstra.com/2026/05/13/bartender-pro-review/) · [MacStories 대안 정리](https://www.macstories.net/roundups/managing-your-mac-menu-bar-a-roundup-of-my-favorite-bartender-alternatives/)
- iStat Menus: [Version history](https://bjango.com/mac/istatmenus/versionhistory/) · [Combined](https://bjango.com/help/istatmenus7/combined/)
- Hazel: [Preview a Rule](https://www.noodlesoft.com/manual/hazel/work-with-folders-rules/create-edit-rules/preview-a-rule/) · [Show Rule Status](https://www.noodlesoft.com/manual/hazel/work-with-folders-rules/manage-rules/show-rule-status/)
- Timing: [The Activities Screen](https://timingapp.com/help/activities)
- CleanMyMac: [Smart Care](https://macpaw.com/support/cleanmymac/knowledgebase/smart-care) · [Safety](https://macpaw.com/support/cleanmymac-x/knowledgebase/cleanmymac-safety) · [Macworld 리뷰](https://www.macworld.com/article/352922/cleanmymac-x-review-macos.html)
- Flow: [Settings](https://docs.flow.app/settings/) · Structured: [Focus Timer 2.0](https://feedback.structured.app/p/focus-timer-20)
- 창 배치: [Rectangle vs Raycast vs Moom](https://klipto.me/blog/rectangle-vs-moom-vs-raycast/) · [Loop](https://github.com/igofind/Loop) · [Moom Custom Actions](https://manytricks.com/moom/help/customactions.html)
- 파일 선반: [Dropover](https://dropoverapp.com/) · [Yoink 리뷰](https://www.macworld.com/article/620102/yoink-review-mac-gems.html) · PopClip: [공식](https://www.popclip.app/) · [Macworld 리뷰](https://www.macworld.com/article/706796/popclip-review.html)
- Shortcuts: [Use variables](https://support.apple.com/guide/shortcuts-mac/use-variables-apdd02c2780c/mac) · [Use If actions](https://support.apple.com/guide/shortcuts-mac/use-if-actions-apd83dcd1b51/mac)
- Things: [Werner Jainek 인터뷰(Lars Bobach)](https://larsbobach.de/mit-things-fokussierter-arbeiten-interview-mit-werner-jainek-podcast-096/) · [MacGeneration 인터뷰](https://www.macg.co/logiciels/2017/05/things-limportant-cest-ce-que-lutilisateur-ressent-lorsquil-utilise-notre-application-98461) · [Mac Power Users(2026-08)](https://www.youtube.com/watch?v=HjrwHFjP0dQ)

크롤링 수집분
- [Raycast macOS Changelog](https://www.raycast.com/changelog) · [CleanShot X Changelog](https://cleanshot.com/changelog)
- [SoundSource 6 What's New](https://rogueamoeba.com/soundsource/whatsnew.php) · 매뉴얼: [Applications](https://rogueamoeba.com/support/manuals/soundsource?page=application-adjustments) · [Quick Configs](https://rogueamoeba.com/support/manuals/soundsource?page=quick-configs) · [Menu Bar Controls](https://rogueamoeba.com/support/manuals/soundsource?page=menu-bar-controls) · [Permissions](https://rogueamoeba.com/support/manuals/soundsource?page=permissions)
- [Bartender 7](https://www.macbartender.com/bartender7/) · [Bartender 6](https://www.macbartender.com/Bartender6/) · [Ice README](https://github.com/jordanbaird/Ice)
- [Paste Updates](https://pasteapp.io/updates) · [Intelligent Clipboard](https://pasteapp.io/blog/intelligent-clipboard)
- 실패: Apple HIG "What's new" 페이지는 JS 렌더링 후에도 본문이 비어 있었다(크롤링 결과 141자). macOS 27 내용은 WWDC26 세션 원문으로 대신했다.

일반 원칙
- [NN/g Empty States](https://www.nngroup.com/articles/empty-state-interface-design/) · [NN/g Progressive Disclosure](https://www.nngroup.com/articles/progressive-disclosure/) · [Laws of UX](https://lawsofux.com/)
- 권한 온보딩 구현: [ZoomIt for Mac PR #46](https://github.com/microsoft/ZoomitForMac/pull/46) · [Flower HUD Onboarding.swift](https://github.com/ylam18/flower-hud/blob/main/Sources/FlowerHUD/Permissions/Onboarding.swift) · [OpenLogi 커밋](https://github.com/AprilNEA/OpenLogi/commit/b883ac456207052121e481b8e9112b90090e819e)

---

## 부록: 이 문서의 한계

- 앱을 직접 실행해 확인하지 않았다. 공식 문서·개발사 글·리뷰에 적힌 동작이다.
- "현재 AOM에 있음/없음"은 `origin/main`에서 이름으로 코드 검색한 결과다(무시 목록 0건, Onboarding 10개 파일 등). 화면에 실제로 노출되는지는 확인하지 않았다. R-50·R-120·R-140·R-190은 "새로 만들기"가 아니라 "노출·기본값 점검"일 수 있다.
- 변경 기록에 적힌 기능은 개발사 발표이며 실제 동작은 확인하지 않았다.
- 지금 체크아웃은 `feat/7.30`이라 이 파일은 커밋하지 않았다. main 기준 작업 브랜치로 옮겨야 한다.
