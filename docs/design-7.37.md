# AOM 7.37 — 7.36 검토 반영: 화면의 대상과 맞는 결과, macOS 14 대상으로 빌드한 WebP, 메뉴 막대 지도의 키보드

```text
무엇을: Codex「AOM-7.36.0 디자인·성능·고아코드 개선명세서」의 P1 7개(F1–F3, D1, D2, R1, B1)와 P2 9개(F4, D3–D6, C1–C3),
        Periphery 재현성, 보존 속성 3개와 테스트 전용 계약 4개의 재검토, 독자 조사에서 찾은 것(§3).
왜: "확인 후 수정 ㄱ 너도 따로 조사해서 검수 후 릴리즈설치까지 해", "전부 수행해. 요청사항 단 한개도 남기지말고".
결과: §1의 16개 항목 모두 반영. 검수 결과는 §4, 성능은 §5.
남은 것: 실기기에서만 확인되는 것(§6).
증거: 커밋 7a6969b(B1), 3edaabe(나머지 전부), fc821e6(첫 CI가 찾은 컴파일 오류·코드 헬스), ea433ba(버전·변경 기록),
      432fa32(F3 테스트), 4696d35(검수 반영), 057ebb2(벤치마크 `ref`·디자인 보드·DESIGN.md), 100c9ee(벤치마크 `baseline`),
      80ad769(macOS 15 WebP 검사·Clipboard 분류 테스트), CI run은 §4.
```

## 1. 명세 항목

| 항목 | 이전 → 이후 | 근거 |
|---|---|---|
| F1 · Compare Files | 파일을 바꿔도 이전 표가 남고, 늦게 끝난 비교가 새 쌍을 덮어씀 → 고르는 즉시 결과를 지우고, 쌍과 세대 번호가 맞는 작업만 제목·본문·busy를 바꿈. 추가·삭제 건수와 첫 변경 위치는 결과에 담겨 뷰가 행을 다시 세지 않음. 큰 그림은 메타데이터로 크기를 먼저 읽고 4,096px 미리보기로 비교하며, 줄여서 비교했다고 카드에 표시 | `FileCompareModel`; `AOM737Tests` testACompareThatFinishesLateLeavesTheNewPairAlone, testTheTextResultCarriesItsCountsAndFirstChange, testHugePicturesAreComparedAtThePreviewSize |
| F2 · 두 패널 브라우저 | 메인 스레드에서 열거·속성·정렬 → 백그라운드에서 정렬한 목록을 폴더와 요청 번호가 맞을 때 한 번 게시. 새 폴더를 읽는 동안 이전 목록과 선택은 비워져 복사·이동 대상이 되지 않음. 전송 완료 새로고침은 합쳐짐. 행 아이콘은 공용 캐시 | `FilesPaneModel`; testTheBrowserEndsOnTheLastFolderAskedFor(A→B→C, 메인 스레드 열거 0회), testManyFinishedTransfersReadTheFolderOnceMore(전송 10건 → 읽기 1회 추가), testFolderListingsSortFoldersFirstAsFinderDoes |
| F3 · 런처 | 캐시가 비면 잠금을 쥔 채 폴더 열거, 결과마다 심볼릭 링크 재해석 → 앱·경로·비교 키·번들 ID를 담은 읽기 전용 스냅샷 하나를 백그라운드에서 만들고, 입력은 마지막 완성본만 읽음(디스크 접근 없음). 갱신은 한 번에 하나. 휴지통으로 옮긴 앱은 즉시 빠지고 Homebrew cask 변경도 갱신 | `PaletteApplications`; testTypingReadsTheLastSnapshotAndScansOnce(앱 500개, 스캔을 붙잡은 채 12자 입력: 즉시 응답, 스캔 1회, 메인 스레드 스캔 0회, 외장 볼륨의 실행 앱 1회) |
| F4 · 입력 통계 | 2,048개가 찬 뒤 입력마다 배열 앞 제거와 통지 → 원형 버퍼, 메인 큐 한 바퀴에 통지 1회, 감지만으로는 Workspace 활동을 다시 계산하지 않음. 실행은 감지와 실행을 한 번의 메인 스레드 이동으로 기록 | `GestureStatistics`; testABurstOfInputsIsOneChangeWhetherTheLogIsEmptyOrFull(빈 로그·가득 찬 로그 각 1만 건, 측정값은 CI 로그의 "AOM-F4"), testTheRingKeepsTheLatestInputsInOrder, testBurstMeasurement(XCTClock·CPU·Memory) |
| D1 · Workspace 활동 | 모듈과 제목으로 묶음 → 실행은 트리거 ID, 캡처·클립은 자체 ID로 묶음. ID 없는 옛 기록은 그 입력을 쓰는 자동화가 하나일 때만 그 자동화로, 아니면 입력 이름으로 표시. 저장 형식은 그대로(ID는 있을 때만 기록) | `WorkspaceRunAttribution`, `WorkspaceActivity.groupKey`; testRunsAreAttributedByTriggerAndSharedOldRecordsShowTheInput, testAutomationRowsDateTheirOwnRuns |
| D2 · CPU 차트 | 배열 순번마다 2초 → 각 값에 측정 시각을 저장하고, 측정이 없던 구간(페이지 숨김·읽기 지연·잠자기)에서 선을 끊음. 숨긴 뒤 돌아와도 옛 값이 "now"에 놓이지 않음 | `SystemToolsStatus.cpuSamples`, `SystemMetricPanel`; `AOMCharacterTests` testTheCPUHistoryKeepsTheLastMinuteByTime |
| D3 · Settings 외관 | 견본과 같은 키의 3분할 선택기, 두 항목 → 한 항목: 넓으면 견본, 좁으면 선택기. 검색 별칭(견본·미리보기·테마·다크·라이트 등)은 한 항목이 모두 받음 | `AppearanceSampleRow`; testAppearanceIsOneItemThatAnswersBothRowsSearches, `AOM736ScreensTests` |
| D4 · Menu Bar 지도 | 포인터와 VoiceOver 동작만 → 지도가 키보드 진입점: Tab, ←→, Home/End, Space/Return(선택), Esc(해제). 커서는 시스템 초점 색으로 그리고 위치를 안내. 이동·이름 변경·선택 해제 뒤 키보드가 그 아이콘으로 돌아옴. 잠긴 아이콘은 "locked"를 읽음 | `MenuBarMapCursor`; testTheMapCursorWalksTheBarLeftToRight, testTheMapTakesTheKeyboardAndTheDetailGivesItBack |
| D5 · Compare 행 | 연한 빨강·초록 배경과 열 위치 → 왼쪽 −, 오른쪽 + 기호, 행마다 줄 번호·종류·좌우 값을 읽는 접근성 설명. 실제 빈 줄("a blank line")과 대응 줄 없음("nothing")을 구분 | `FileDiff.Row`, `FileCompareRows`; testCompareRowsAreMarkedAndReadWithoutColour, `AOM729Tests` |
| D6 · 1320pt 스냅샷 | 요청 1320×860이 실제 1024×674(CI 화면 1024×768) → 미리보기 창은 화면에 맞춰 줄지 않고 촬영 직전 요청 크기를 다시 적용. 창마다 요청 크기·frame·content rect·배율·PNG 크기를 JSON으로 남기고, 미도달 크기는 `unverified.txt`, 1320pt의 Automation(목록·단계·인스펙터)과 Folder Rules(목록·상세·인스펙터)는 페이지가 기록한 배치로 검사 | `AOMPreviewWindowFrame`, `AOMPreviewLayoutReport`, `scripts/ui-snapshot-matrix.sh`; testA1320PointWindowHasRoomForEveryPane, testTheSnapshotMatrixRecordsSizesAndChecksTheWideLayout |
| R1 · WebP | 앱 최소 macOS 14.0, 번들 libwebp·libsharpyuv 27.0 → libwebp 1.6.0을 소스(sha256 고정)에서 macOS 14.0 대상으로 빌드, `@loader_path`로 연결, 앱 밖 라이브러리를 부르면 패키징 실패. 릴리스는 모든 바이너리의 최소 OS가 앱보다 새로우면 실패하고, 빌드 러너(macOS 27)와 GitHub이 아직 제공하는 가장 오래된 macOS(15) 러너에서 DMG의 코덱으로 그림을 인코딩·디코딩(크기·알파 대조)한 뒤에만 게시. macOS 14는 최소 OS 검사로만 확인(아래 §3). 코덱이 안 뜨는 Mac에서는 Capture 설정이 저장 전에 알림 | `scripts/build-webp.sh`, `scripts/bundle-webp.sh`, `release.yml`(job `webp-oldest-macos`), `WebPEncoder.selfTest`(`--aom-selftest-webp`); testTheWebPSelfTestRoundTripsSizeAndAlpha, testTheReleaseBuildsTheCodecForTheAppsMinimumMacOS |
| B1 · 벤치마크 | 첫 파일 뒤 exit 1, 요약 생략 → 스스로 끝난 프로세스의 정리 실패는 무시, 전환을 first·rebuilt·cached로 구분, 파일·표본·재열기·유휴 표본이 모자라면 요약이 실패. 빈 프로파일 표본은 한 번 다시. 다른 빌드를 재는 `ref`, 같은 job에서 번갈아 재는 `baseline`과 비교 요약 | 커밋 7a6969b·057ebb2·100c9ee, `scripts/summarize-bench.py`, `scripts/compare-bench.py`, `scripts/test_summarize_bench.py`(9건), `perf-bench.yml`; run 47049247696(§5) |
| C1 | `FolderRulesStore.loadMemory()`, `SnapEditors.saveMessage`, `TextActionsPage.previewRequested`, 헤더의 `archive_read_has_encrypted_entries` 삭제 | testDeletedOrphansStayDeleted |
| C2 | `SystemInstrumentHeader`(와 함께 남았던 `AOMRingGauge`, `gaugeValue`, `WorkspaceGridWidthKey`) 삭제, 메모리 압력 표현은 실제 패널이 쓰는 순수 함수로 | `AOMCharacterTests` testMemoryGaugeTakesThePressureColourNotTheFill |
| C3 | `didDismiss`는 테스트만 호출 → 패널 5개(런처, 클립보드 선반, 메뉴 막대 패널, 창 전환기, 드롭 선반)가 표시 회차를 `Slot`에 쥐고 닫힐 때 놓음. 페이드는 끝날 때 놓고, 늦게 놓은 옛 회차는 새 표시를 건드리지 않음 | `AOMOverlayCoordinator.Slot`; testClosingAPanelEndsItsShowingButNotANewerOne, testEveryPanelHoldsAndReleasesItsShowing |

## 2. 보존 속성과 테스트 전용 계약

- **Capture 속성 3개**: `ocrKeepsLineBreaks`는 읽는 곳이 없어 선언만 삭제(같은 키의 행은 Settings의 `ocrLineBreaks`가 유지, 저장된 값은 그대로). `recordingShowsCursorChoice`·`keystrokeModifiersRaw`는 `CaptureSettings` 정적 값으로 그리는 행을 다른 창에서 바꿨을 때 다시 그리게 하므로 유지.
- **Swish 5개**: 명세대로 유지.
- **`trend`**: 날씨 카드 상세 끝에 표시(시계 아이콘). **`restoreSettings`**: 앱에서 삭제, 테스트는 앱의 복원 경로(`readSettings` → `apply`)를 그대로 씀. **`actionTarget`**: 삭제(앱은 `AOMStableSelection.reconcile`로 선택을 보이게 유지). **`passThrough`**: 앱에서 삭제, 테스트의 private 함수로.
- **`stopStarted`·`hasFiles`**: 테스트 지원용으로 유지. 7.37이 더한 테스트 장치는 런처 스냅샷의 `PaletteApplications.reset()`·`isRefreshing`·`scans`(전역 스냅샷을 테스트마다 비우고 스캔 횟수를 셈)와 Clipboard의 `ClipboardIntelligence.classifier`(앱도 모든 분류를 이것으로 함, `destinationReader`와 같은 방식)다. 런타임 진입점(@main, delegate·override, DropDelegate·Layout, NSServices, XPC, 확장 principal class, Ulanzi JS)은 손대지 않음.

## 3. 독자 조사에서 찾은 것

- **Archive 도구**도 F1과 같은 문제: 읽는 중 다른 아카이브를 열면 먼저 연 쪽 목록이 나중 이름 아래 채워질 수 있었다(Extract Selected도 그 목록에서 골랐다). 목록에 번호를 붙여 최신 것만 반영(`ArchiveToolModel`, testAnArchiveReadLastDoesNotFillTheNewerArchivesList).
- **Clipboard 첫 방문**(B1 프로파일): 첫 렌더가 보이는 카드마다 메인 스레드에서 분류(NLTagger·데이터 감지기 시작)했다. 기록이 로드되면 최신 120개를 백그라운드에서 미리 분류하고, 그사이 메인 스레드가 낸 판정은 덮지 않는다. 모든 분류는 교체 가능한 `classifier` 하나를 거친다(testTheNewestClipsAreClassifiedOffTheMainThread: 백그라운드 3건, 방문 시 재분류 0건, 메인 스레드 판정 유지). 속도 수치는 주장하지 않는다: 미리보기 벤치마크는 샘플 클립을 첫 방문 때 넣어서 미리 분류할 것이 없고, 변경 기록도 "더 빠른 첫 방문"에서 동작 설명으로 바꿨다.
- **코드 헬스가 깨진 빌드를 통과시켰다**: 두 작업 모두 `swift build … | tail`이라 빌드 실패가 가려졌고, 7.37 첫 CI에서 앱 빌드가 실패했는데도 compile-timing과 dead-code(Periphery)가 성공으로 끝났다. 빌드 상태(`PIPESTATUS[0]`)로 실패시키고, 실패 사유를 상태 파일에 남김(fc821e6, testCodeHealthFailsWhenItsBuildFails).
- **Periphery 수동 실행**: `workflow_dispatch`의 `ref`(태그·브랜치·커밋), 자격 증명 비보존, 상태 파일에 커밋 기록, 업로드는 `if: always()`. 이 기능으로 7.36 태그를 스캔해 기준선을 만들었다(run 47043398949, ec36a79, 498건). 7.37(ea433ba, run 47042252771)은 488건: 명세의 13개(`didDismiss`·`trend`가 앱 경로에 연결되고 `loadMemory`·`restoreSettings`·`AOMRingGauge`·`gaugeValue`·`passThrough`·`actionTarget`·`ocrKeepsLineBreaks`·`saveMessage`·`SystemInstrumentHeader`·`previewRequested`·`merged`의 미사용 인자 삭제)가 사라졌다. 새로 생긴 3건 중 Compare 결과의 `summary`(테스트만 읽음)는 VoiceOver가 "−1  +2" 대신 읽는 문장으로, 테스트만 쓰던 `merged(_:running:folders:)`는 삭제하고 테스트를 스냅샷 경로로 옮겼다(4696d35). 남은 1건은 위의 테스트 장치 `reset()`.
- **보안 규칙 위반 1건**(테스트가 잡음): B1에서 고친 벤치마크 워크플로가 스크립트 안에 `${{ inputs.runs }}`를 넣었다. env로 전달(4696d35).
- **공유 러너에서 시간대가 다른 벤치마크는 비교되지 않는다**: 7.37 첫 측정(run 47042859813)은 테스트·스냅샷·코드 헬스와 겹쳐 돌았고 중앙값이 7.36 기준선보다 약 20% 높았다(busy 1.21배, 메인 스레드 CPU 1.18배). 대기(busy − CPU)는 작아서 늘어난 것은 CPU 시간이지만, 가상 머신에서는 호스트가 vCPU를 빼앗긴 시간도 게스트의 스레드 CPU 시간에 들어간다. `perf-bench.yml`에 `ref` 입력을 더해 두 빌드를 같은 시각에 깨끗한 빌드로 쟀지만(057ebb2; 커밋은 40자 SHA여야 checkout이 찾는다) 두 VM도 1.28배로 갈렸고, 같은 7.36 코드가 VM 사이에서 14% 달랐다. 그래서 `baseline` 입력으로 한 job 안에서 두 빌드를 번갈아 재고 `scripts/compare-bench.py`가 페이지별 비와 쌍별 비를 요약하게 했다(100c9ee). 그 결과 차이가 없었다(§5).
- **GitHub이 macOS 14 러너를 은퇴시켰다**: R1의 macOS 14 검사 job이 러너를 받지 못하고 취소됐다(tests run 47044657795, "The configuration 'macos-14-arm64-us-default' is not supported"). 게시가 이 job을 기다리므로 그대로 두었다면 7.37은 영영 게시되지 않았다. GitHub의 arm64 macOS 러너는 이제 15·26·xcode-27뿐이라, 검사는 가장 오래된 macOS 15에서 돌고(job `webp-oldest-macos`; 7.36의 macOS 27용 코덱은 15에서도 로드되지 않으므로 같은 결함을 잡는다) macOS 14는 모든 바이너리의 최소 OS 정적 검사가 맡는다. `release/` 브랜치의 테스트 job도 macos-14를 요청하고 있어 macos-15로 바꿨다. 테스트가 두 워크플로의 `runs-on`에 macos-14가 없음을 확인한다.
- **7.37.0이 7.36.0의 빌드 번호로 게시됐다**(내 실수): 버전 커밋(ea433ba)이 CFBundleShortVersionString만 올려 태그가 `aom-v7.37.0-b2026120202-gfd93b57f1139`다. 앱은 빌드 번호를 설정 화면 표시와 진단에만 쓰고(업데이트 비교 없음) 같은 버전 릴리스가 둘이 되지 않도록 다시 게시하지 않았다. 대신 게시 단계가 새 릴리스의 빌드 번호가 최신 릴리스보다 크지 않으면 거부한다(이미 게시된 빌드의 재실행은 업로드만; 같은·낮은·높은·이전 없음 네 경우를 가짜 `gh`로 확인, testANewReleaseNeedsAHigherBuildThanTheLastOne). main에는 다음 릴리스 때 들어간다.
- **디자인 보드가 1320pt 그림을 거부했다**: 가져오기가 화면마다 폭 하나(7.33의 1024)만 받아, D6로 실제 1320pt가 된 after 그림을 "다른 창"으로 판정했다. after 폭을 따로 기록(`afterWidth`)하고 가져오기·검사가 각 그룹의 폭을 대조(057ebb2).

## 4. 검수 (CI)

| 검사 | run | 결과 |
|---|---|---|
| 첫 실행(3edaabe) | 47015887999 외 3개 | 컴파일 오류 1개(`$totalFired`: F4에서 `@Published`를 없앤 속성을 Workspace가 구독) → fc821e6 |
| 테스트(432fa32) | 47042846484 | 979개 실행, 실패 1(워크플로 규칙, 위 §3) → 4696d35, 건너뜀 17. 7.37 테스트 26개 모두 통과 |
| 스냅샷(ea433ba) | 47042244786 | 84장(라이트·다크 각 42: 82장 + Folder Rules 인스펙터 2장). 크기를 요청한 28장 모두 도달(1320×860 PNG 1320×860, 배율 1), `unverified.txt`·`failures.txt` 없음. 1320pt Automation: 목록·단계·인스펙터(편집기 아래, 페이지 폭 1083), Folder Rules: 목록·상세·인스펙터(옆) |
| 코드 헬스(ea433ba) | 47042252771 | 빌드 성공을 확인한 뒤 compile-timing, Periphery 완료(§3) |
| 코드 헬스(7.36 태그) | 47043398949 | 기준선 498건(§3) |
| 테스트(4696d35) | 47044657795 | 980개 실행, 실패 0, 건너뜀 17. F4 측정값 "AOM-F4": 1만 건 15 ms(빈 로그)·18 ms(가득 찬 로그), 통지 1회, Workspace 재계산 0. 패키징과 빌드 러너의 WebP 자체 검사 통과. macOS 14 WebP job은 러너 은퇴로 시작 전 취소(§3) → 80ad769 |
| 테스트(80ad769) | 47050324325 | 981개 실행, 실패 0, 건너뜀 17. `AOM737Tests` 28개 모두 통과(testTheNewestClipsAreClassifiedOffTheMainThread 포함), 워크플로 규칙 통과. F4 1만 건 9 ms·16 ms. `webp-oldest-macos`: macOS 15.8.2 러너에서 DMG의 코덱이 64×48 그림을 인코딩(224 B)·디코딩, 알파 0·128·255 일치 |
| 벤치마크 | 47042859813, 47045764230·47045768184, 47049247696 | §5 |

## 5. 성능 (B1 벤치마크: Debug, Apple M1 Virtual 3코어, macOS 27.0.1)

| 비교 | run | 결과 |
|---|---|---|
| 7.37 첫 측정 vs 7.36 기준선: 다른 시각·다른 VM, 테스트·스냅샷과 겹침 | 47042859813 vs 47007243368 | 중앙값 약 1.2배(busy 1.21, 메인 스레드 CPU 1.18) |
| 7a6969b vs 057ebb2: 같은 시각, 두 VM | 47045764230, 47045768184 | CPU 1.28배(부트스트랩 95% 1.19–1.45). 같은 7.36 코드도 두 VM에서 14% 달랐다 |
| **7a6969b vs 100c9ee: 한 VM에서 번갈아 4회씩** | **47049247696** | **CPU 0.99, busy 1.00(38개 페이지·전환 칸의 기하평균). 나란히 잰 쌍의 CPU 비 1.16·0.87·0.94·1.12, 중앙값 1.03** |

- 결론: 7.37의 페이지 전환은 7.36과 구별되지 않는다. 앞의 1.2–1.3배는 VM 차이였다. n=4인 칸 하나는 ±15–40% 흔들리고(Automation first 1.42, Clipboard cached 1.39, Workspace rebuilt 0.85 등) 쌍 사이 흔들림도 0.87–1.16이라, 임계값은 아직 두지 않는다.
- Capture 첫 방문 0.45배는 제품이 빨라진 것이 아니다. 7.37 벤치마크가 샘플 캡처를 측정 전에 만들고, 7a6969b는 첫 방문에서 만든다.
- 같은 VM에서 창 다시 열기 CPU 중앙값 282.5 → 302.9 ms, 유휴 CPU 1.4 → 1.8 %, 메모리 최대 159.7 → 159.4 MB(유휴는 30초 표본 하나씩).
- F4: 위 §4의 측정값(1만 건 15·18 ms, 통지 1회).
- 100c9ee의 앱 코드는 4696d35와 같다. 이후 80ad769는 Clipboard 분류 함수를 seam으로 뺀 것뿐이다. Clipboard 첫 방문은 이 벤치마크로 잴 수 없다(§3).

## 6. 하지 못한 것 · 실기기 확인

- D4: 키보드 탐색을 켠 실제 Tab 도달과 VoiceOver 낭독은 실기기 확인 대상(CI는 코드 경로와 커서 논리만).
- F1: 4K·8K 연속 교체 시 Allocations 해제는 Instruments로 확인하지 않았다(테스트는 미리보기 크기·축소 표시).
- F2: Instruments 대신 주입한 열거기로 메인 스레드 호출 0회를 확인.
- R1: macOS 14에서의 실행은 확인하지 못했다. GitHub이 macOS 14 러너를 은퇴시켜, macOS 15 러너의 DMG 자체 검사와 모든 바이너리의 최소 OS(14.0) 정적 검사로 대신한다.
