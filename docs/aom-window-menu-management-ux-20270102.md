# AOM 메인 창 UX · Window Tiling / Menu Bar 관리

기준: `0a4f76553be1161cd6767c3bad382dcb01bfde24` (9.20.0). 메인 관리 화면과 탐색 안내·테스트만 수정했다. 실제 창 이동/아이콘 숨김/권한 처리의 action 코드는 유지. 팝오버 UI 구성·스타일과 릴리스 노트는 수정하지 않았다.

## 관찰과 구현

- 기존 Window Tiling: 큰 데스크맵 뒤 이름 목록·선택 위치가 떨어져 있고, Saved Windows/Scenes/Switcher는 Tools, 제스처·키·고급 조작은 More Options 안에 있었다. 수정: 상단 고정 4개 작업영역, 직접 Saved Windows/Scenes/Switcher 버튼, 이름·앱·디스플레이 검색 및 최대 6행 스크롤 목록, 선택한 창과 적용 대상/위치 조작을 우선한다. Return은 배치 버튼 초점 이동만 수행한다. 지도는 명시적 Show Desktop Map and Drag Windows로 제공한다. 전체 창 레이아웃 저장/관리는 단일 창 배치와 분리했다.
- 기존 Menu Bar: 10개 관리 pane 중 6개는 Settings 메뉴 뒤에 있었다. 수정: Manage Menu Bar Icons / Customize AOM의 고정된 10개 직행 버튼. 기본 이름 기반 List와 기존 Drag Layout을 명시적 전환으로 제공한다. 선택 상태, 위치 판독, 원래 이동/권한/복구 action을 유지한다. Setup topic·Guide와 오래된 경로 안내 문구 세 개만 수정하여 새 메뉴 이름과 일치시켰다.
- 문서의 `docs/images/window-tiling.png`, `docs/images/menu-bar.png`를 직접 확인했다. 과거 스냅샷 구조 참고이며 최신 실행 결과로 간주하지 않았다.

## 설계 참고

- [Apple Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/): 윈도우 크기와 키보드 입력에 맞춘 조작.
- [Apple Lists and Tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Apple Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars): 선택·역할이 보이는 행, 안정적인 탐색.
- [Apple Menu Bar 설정](https://support.apple.com/en-ae/guide/mac-help/mchl4af84660/27/mac/27), [Desktop & Dock 설정](https://support.apple.com/en-gb/guide/mac-help/mchlp1119/mac): 실제 macOS의 역할 기반 설정과 명시적 동작.
- [Samsung One UI Lists](https://developer.samsung.com/one-ui/comp/list.html), [One UI Overview](https://developer.samsung.com/one-ui/index.html): 중요도에 따른 그룹과 읽기/조작 영역 분리. 모바일 외형을 복제하지 않고 기존 macOS 디자인 토큰에 적용했다.

## 검증 범위

Ubuntu 기존 `scripts/ci-static-checks.sh`와 `git diff --check` 통과. XCTest 계약 추가(모든 pane 직접 노출, 메뉴 이름·설정 안내 일치, 6/7행 스크롤 경계, 창 배치 4영역). Swift 컴파일·실제 XCTest·새 Mac screenshot·VoiceOver·디스플레이/실제 창 및 메뉴 아이콘 이동은 실행하지 않았다. 최종 확인은 macOS 최소/기본/넓은 창, 밝은/어두운 테마, 입력 도구를 포함해 별도 진행한다.
