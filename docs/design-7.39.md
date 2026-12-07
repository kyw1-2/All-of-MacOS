# AOM 7.39 — 조용한 도구: 색은 사이드바에, 큰 제목은 하나, Audio 바는 카드로

```text
무엇을: 7.34 "Line colours" 장식(페이지 띠·레일·정거장, 모든 페이지의 마크+대제목, Audio의 검은 판)을 걷어냈다.
왜: 사용자의 "디자인같은거 오라클서버에 관련 앱 명세서 보고 좀 다시 해줘라. 너무 안이뻐짐 또."
근거: Oracle /home/ubuntu/aom-killer-20261126/report "AOM 7.21 상용앱 역공학 기능·UI 적용 분석" §5.2–5.3,
      /data/work/rea/design-apps 디자인 레퍼런스 명세서(10종), /data/work/rea/aom-ux-20261117 01·02·04·08.
결과: 공통 컴포넌트 4개(AOMPage, AOMPageHeader, AOMSection, AOMDisplayPlate)와 Workspace·Capture 수정. CI 테스트 1,012개 실패 0(건너뜀 17, run 47337642622), 스냅샷 86장(run 47337647676).
```

## 1. 보고서가 말한 원인과 이번 대응

| 보고서 §5.2 원인 | 7.38 화면 | 7.39 |
|---|---|---|
| 큰 identity 마크 + 짧은 부제("앱 소개 슬라이드") | 모든 페이지가 마크 + Large Title 26 pt 굵게 | 마크와 큰 제목은 Workspace만, 나머지는 Title 2 상태 문장 |
| 모듈별 색이 정보가 아니라 장식 | 페이지 위 4 pt 띠 + 170 pt 색 틴트, 왼쪽 레일과 섹션 정거장 | 띠·틴트·레일·정거장 제거, 색은 사이드바 마크와 데이터 계열에만 |
| 카드의 평면성 | (7.22에서 헤어라인 추가됨) | 유지, DESIGN.md "Surfaces"에 명시 |
| (보고서 원칙 4: 액센트 1개 + semantic) | Audio 출력 바가 라이트에서도 검은 판 | 카드 표면, 글자는 text/textSecondary, 음소거는 dangerText |

하지 않은 것: 사이드바 선택색 중립화(보고서 §5.5가 시스템 액센트 유지를 권고), 페이지 전환 애니메이션(01 §0.10 금지).

## 2. 바뀐 코드

- `AOMLineWorld.swift`: `AOMLine`, `AOMLineBand`, `AOMLineRail`, `AOMStation`, 환경값과 모디파이어 삭제. 남은 것은 런처 필드, 판(이제 `aomCard`), 자동화 흐름 줄.
- `AOMComponents.swift`: `AOMPage`가 띠·레일을 그리지 않는다. 도구 페이지 머리말은 `AOMFont.pageTitle`(`toolText`).
- `AOMTokens.swift`: `headerShowsMark`는 Workspace만 true.
- `AudioWorkspaceView.swift`: 출력 바 색을 표면 색으로.
- 테스트: `DesignSystemRulesTests`의 7.34 규칙 2개를 7.39 규칙(`testOnlyWorkspaceShowsTheHeroMark`, `testColourStaysInTheSidebarMarks`)으로 교체.

## 3. 확인

- CI 테스트 run 47337642622: 1,012개, 실패 0, 건너뜀 17(System Tools 실환경 검사).
- UI 스냅샷 run 47337647676(2aa459a)을 7.38 세트(run 47327470036)와 나란히 봤다: Audio·Files·Folder Rules(라이트·다크)에서
  위쪽 띠·틴트와 왼쪽 레일·정거장이 사라졌고, Audio 출력 바는 카드, 도구 페이지 제목은 Title 2, Workspace 머리말은 그대로.

## 4. 남은 것

- 실기기 확인: computer use가 AOM(메뉴 막대 전용 앱)을 찾지 못해 사람이 봐야 한다.
- 보고서의 나머지 화면별 안(§5.4: Capture 녹화 주 버튼, System Tools 선버스트, Clipboard 의미 검색 토글, 메뉴 막대 패널 마스터 스위치)은 이번 범위 밖.
  - 7.40: Capture 녹화 주 버튼, Clipboard 의미 검색 토글, 메뉴 막대 패널의 일시정지 줄(마스터 스위치 옆 Resume)은 반영. System Tools 선버스트는 7.22.0부터 있는 Rings 보기로 대신하고, 이번에는 VoiceOver 이름만 더함.
