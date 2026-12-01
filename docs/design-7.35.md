# AOM 7.35 — 메뉴 막대 지도, 클립보드 잠금 안내, 설정 행 통합, 데이터로 만드는 비교 보드

```text
무엇을: Menu Bar 지도, 잠금 안내·설정 행(P0), 비교 보드(S2), 리뷰 P0 4건(백업·동기화·회의·Ask AI)을 고쳤다.
왜: 수정현황 명세서 S2·S3, 사용자의 "전부 ㄱ", Codex 7.35 종합 개선 명세서의 배포 전 우선 수정 4건.
결과: 16개 화면 상태는 아래 표(design-board.json에서 생성). 보드 88 KB, 이미지 WebP 69장 2.0 MB.
남은 것: 실기기 확인(이 세션에 화면 제어 없음), 리뷰 P1·P2 대부분(§7), 미착수 화면 10개.
증거: CI 테스트 run 46732049191, 스냅샷 run 46732092399, 보드 검사 run 46727396657.
```

## 1. 상태 (원본: `docs/design-board.json`, `scripts/build-design-board.py table`의 출력)

구현 5 / 실기기 확인 0 / 부분 1 / 미착수 10

| # | 화면 | 상태 | 실기기 | 빠진 것 |
|---|---|---|---|---|
| 01 | Workspace | ● 구현 | — | — |
| 02 | Automation | ◐ 부분 | — | 분기 편집기 없음 |
| 03 | Window Tiling | ○ 미착수 | — | — |
| 04 | Capture | ● 구현 | — | — |
| 05 | Clipboard | ● 구현 | — | — |
| 06 | Audio | ● 구현 | — | — |
| 07 | System Tools | ○ 미착수 | — | — |
| 08 | Activity | ○ 미착수 | — | — |
| 09 | Folder Rules | ○ 미착수 | — | — |
| 10 | Text Actions | ○ 미착수 | — | — |
| 11 | Files | ○ 미착수 | — | — |
| 12 | Focus | ○ 미착수 | — | — |
| 13 | Menu Bar | ● 구현 | — | — |
| 14 | Settings | ○ 미착수 | — | — |
| 15 | Launcher | ○ 미착수 | — | — |
| 16 | Menu Bar Panel | ○ 미착수 | — | — |

## 2. 바뀐 것

| 화면 | 이전 → 이후 | 근거 |
|---|---|---|
| Menu Bar | 설정 목록 8개 + 구역 편집 → 전폭 메뉴 막대 지도 + 구역 3개 + 선택 아이콘 이동 | `MenuBarMap`, `MenuBarControlPage` |
| Clipboard | 잠금 라벨만 → 이유 1줄, 재시도 시점, Try Again, 승인 대기 표시 | `ClipboardLockNotice` |
| Settings | `HubRowShell`이 따로 그림 → `AOMSettingRow`로 그림(30/38 pt, 20 pt 아이콘) | `SettingsHub.swift` |
| 비교 보드 | 5.2 MB 손편집 HTML → JSON + 생성기 + 검사, 88 KB | `scripts/build-design-board.py` |

## 3. Menu Bar 지도 (명세 §13)

- 맨 위: 실제 메뉴 막대 순서(앱 메뉴, Always Hidden, 구분선, Hidden, ❮, Shown)를 전폭으로. 숨은 아이콘은 흐리게.
  각 구역 아래 괄호선과 개수. 좁은 창에서는 막대만 오른쪽 끝부터 가로로 스크롤한다.
- 그 아래: 기존 구역 3개(드래그 이동 유지). 아이콘을 선택하면 위치("3 of 9 in Shown, from the left"),
  허용된 이동(숨기기 꺼짐이면 Shown만), 결과 문구가 붙는다.
- 이동할 수 없는 아이콘: 이동 버튼 대신 이유, Setup Guide, "⌘-드래그 후 Refresh" 안내. 거짓 성공 표시가 없다.
- 나머지 설정 7개(General, Item Settings, Bar, Hotkeys, Advanced, Weather, AOM Menu)는 머리글의 Settings 메뉴로
  옮겼다. 열면 "‹ Menu Bar Layout"(⌘[)으로 돌아온다.
- 접근성: 같은 아이콘 둘도 "VPN, Shown, 1 of 2"처럼 구역과 위치로 구별된다(테스트).

## 4. 클립보드 잠금 (UX-03)

이유("Saved history waits for the login Keychain"), 재시도 시점("AOM asks again on unlock, wake or when you open
it"), Try Again. macOS가 묻는 중이면 "Answer the Keychain prompt". 셸프와 Clipboard 페이지 모두. 승인되면 목록은
스토어가 다시 그린다. 문구는 60자 이내(테스트).

## 5. 비교 보드 (S2, BRD-01~18)

- 데이터: `docs/design-board.json` 하나. 상태는 `implemented` `verified` `partial`(+`missing`) `unstarted`.
- 생성: `build`(HTML), `import <스냅샷 폴더>`(CI 스냅샷 → `after` WebP), `table`(이 원장의 표), `check`.
- 화면: 왼쪽 레일 248 px(상태 개수 4칸, 필터, 16개 목록과 상태 기호), 이전·이후 비교, 이후는 구현된 화면이면
  CI 스냅샷, 미착수면 개편 시안(실제/시안 전환). 노트 4칸(관찰, 방향, 이동과 상호작용, 검수 기준)과 좁은 폭 각주.
- 조작: J/K·↑/↓ 화면, 1·2·3 보기, T 외관, / 검색, Esc, 이미지 클릭 1.5배. 딥링크 `#capture/after/dark`.
- 검사(`check-design-board.py`, 워크플로 `AOM design board`): 화면 16, 상태 합, partial 사유, 이미지 존재,
  생성물 일치, 300 KB 이하, base64 없음, 본문 4.5:1·테두리 3:1, 글자 11 px 이상, 제목 20자 이하.
- CI 화면이 1024×768이라 "1320×860" 스냅샷은 1024×674로 잘린다. 보드 이미지는 그 크기다.

## 6. 리뷰 반영 (Codex, AOM-7.35 종합 개선 명세서)

| ID | 문제 | 수정 | 테스트 |
|---|---|---|---|
| P0-01 | 일부만 읽힌 목록으로 미러·원격 삭제 계획 | `BackupEngine.scanReport`가 못 읽은 경로를 기록, 양쪽을 다 읽은 정상 실행에서만 삭제·SafetyNet 만료. 원격 목록은 한도에서 남은 폴더를 알림, 계획은 그 경로를 보류 | `AOM735Tests` 4개 |
| P0-02 | 미리보기 후 폴더·옵션을 바꿔도 이전 계획 실행 | 계획에 연결(설정 포함)·두 폴더·방향·정책을 저장, 바뀌면 폐기, 실행은 저장값으로만. 늦은 응답 폐기, 성공한 경로만 기준선 갱신 | 2개 |
| P0-03 | 같은 분·같은 제목 회의가 폴더 공유, 준비 중 중복 시작 | 시작 즉시 `.preparing`, 폴더를 배타적으로 생성("… 2"), 실패 시 정리 | 1개 |
| P0-04 | @clip이 비공개·일시적 표시 무시 | `AOMPasteboardPrivacy` 공통 정책, 표시가 있으면 읽지 않고 사유만 | 1개 |
| P1-03 | 결과 파일 쓰기 실패에도 "Meeting Saved" | 단계별 확인, "Meeting Saved in Part"와 실패 단계 | 1개 |
| P1-07 | 중간 읽기 오류를 EOF로 취급해 검증 통과 | 읽기 실패는 해시 없음 | 1개 |
| P1-08 | 보드의 Settings·Launcher·Panel 이미지가 Workspace | 화면별 창 번호(`window`), 폭 검증, 전부 아니면 아무것도 안 가져옴 | 보드 검사 |
| 검수 | 지도 메뉴명 줄바꿈, 고정 Finder 메뉴, 잠금 안내 좁은 폭, 페이더 키보드 | 고정 폭·단계별 대체, "App menus" 자리 표시, 줄바꿈·독립 초점, ↑/↓/Home/End | 스냅샷 |

## 7. 하지 못한 것

- **실기기 확인(UX-02):** 이 세션에는 맥 화면을 보거나 조작하는 도구가 없다. 980×600 창에서 Audio의 Safari
  페이더·Zoom 음소거와 Workspace 첫 화면을 사람이 확인해야 `verified`로 올릴 수 있다.
- 리뷰 P1-01(2FA 저장 일관성), P1-02(Ask AI 전송 위치 표시), P1-04(Folder Rules 이력), P1-05·06(캡처 색인·
  드래그 사본), P1-09~12(배포 필터·아키텍처 표시·UI 검사 실패 조건·성능 측정), P1-13·14(시간 기록 삭제·녹화
  복구 목록), P2 전부. Capture 키보드 확대·이동, Workspace 반복 활동 묶기.
- Automation 분기 편집기(UX-08), Activity 타임라인(UX-06), Focus 세션 화면(UX-07), 가운뎃점·고정 폰트 정리
  (UX-10·11), Increase Contrast 점검(UX-12).
