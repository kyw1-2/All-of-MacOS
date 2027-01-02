# AOM 9.21 Max 4차 추가 백엔드 개선 (2027-01-02)

- 4차 시작: `c4b7f572516aa4465f897ac76b2d2c0583a6c9a7` (기존 1~3차 인계 브랜치 및 ZIP 유지)
- 별도 브랜치: `astra/9.21-max-pass4`. 초기 체크포인트 `3a15f5edd74d6b434c47116aade38009d34a12d4` 이후 fast-forward 이력만 추가했다.
- 4차 코드 커밋 11개, 변경 코드·테스트 파일 21개(+1145/-199), 신규 XCTest 메서드 20개. 별도 명세 커밋 1개. 세 명의 Astra 담당이 분리 worktree에서 구현하고 통합 담당과 독립 검수자가 소스를 검토했다. 실제 MacBook 작업폴더, 사용자 데이터, 클립보드, 프로세스, 장치, 인증정보는 이 검토에 사용하지 않았다.

## 고친 경로

| 영역 | 정적 소스 문제와 추가 구현 | 합성 테스트 확인 항목 |
|---|---|---|
| App Rest | 전체 PID/자손 조회 중 앱을 다시 사용하고 배경으로 돌아가면 옛 요청이 새 지연을 무시하거나 중복 전체 조회를 만들었다. PID별 요청 하나를 유지하고 앱 사용·정책 변경·잠금이 티켓을 무효화한다. 전체 조회 뒤 소리를 확인한다. 공유 잠금 안에서 임시 깨우기·재정지 상태와 신호를 직렬화하며 검사·만료를 한 번에 수행한다. 종료 취소 추정 콜백도 동일 종료 티켓에 묶는다. | 20회 중복 요청, 앱 활성화 이후 늦은 응답, 재예약, 잠금·정책 변경, 같은 PID의 새로운 임시 wake 및 시간 연장. |
| Lid Awake | 설정/전원 이벤트가 몰리면 privileged XPC lease renewal이 쌓이고, helper의 응답/종료가 없거나 오래된 콜백이 새 세션에 적용될 수 있었다. 티켓 하나, 최소 10초 간격, 8초 응답 제한을 적용하고 폐기된 연결을 무효화한다. 종료된 세션의 지연된 스위치 해제를 차단한다. helper 장애 시 실제 절전 복구가 이미 완료됐다고 단정하지 않는다. | 모의 lease 갱신 폭주·중복 응답, stop/start와 늦은 응답. 실제 pmset/SMC/전력 조작 없음. |
| 앱별 네트워크 사용량 | 창을 닫을 때 Task만 취소하고 blocking nettop 작업 슬롯을 먼저 반환하면 재열기에서 전체 프로세스 조회가 겹친다. 실제 읽기가 끝날 때까지 슬롯을 보존하고 새 세대의 요청 하나로 합친다. 이전 창 값은 현재 값처럼 보이지 않게 한다. | 모의 blocking read 중 화면 잠금/해제 10회·수동 refresh, 동시 스캔 최대 하나, 옛 행 미표시. |
| Dual-pane 전송·Shelf | 충돌 질문 중 원본이 바뀌면 나중 enqueue 시 읽은 새 버전을 승인된 내용으로 간주했다. 최초 검토의 원본·대상 inode/종류/mtime/ctime/크기 및 목적지 폴더 신원을 보존하고 복사/Trash/게시 직전에 확인한다. 디렉터리 이동 시 held descriptor로 원래 준비 파일 경로를 확인하고 stage 완료 시 stamp를 고정해 게시/롤백 직전에도 재검증한다. 타인의 EEXIST 준비 파일은 삭제하지 않는다. | 확인 중 원본·목적지·폴더 교체, staging 경로·leaf 교체, 충돌 및 정상 retry. |
| 디스크 간 이동 | 목적지 메타데이터가 동일한 손상된 복사본을 확인된 내용으로 판단하면 원본이 사라질 수 있었다. cross-volume move에서만 1MiB 단위 바이트 비교, 실제 읽은 양, descriptor identity, 양쪽 전체 트리·이름·종류·링크 내용을 전후 검증한다. 실패, 변경 또는 취소 시 원본을 보존하고 별도 검증 상태를 보여준다. 같은 볼륨 rename·일반 copy에는 이 추가 비교를 강요하지 않는다. | 같은 크기·mtime 복구 변조, 검증 중 취소, 숨김 파일·심볼릭 링크의 실제 데이터비교. |
| 이미지 개인정보 가리기 | OCR/얼굴 감지에서 가림·다른 도형의 변경을 최종 확인에 반영하지 않았다. 스캔한 전체 불변 문서 revision·scale을 고정해 기존 가림 삭제/이동이나 레이어 변경 뒤 오래된 결과를 적용하거나 완료라고 표시하지 않는다. 단순 blur/pixelation은 안전 가림으로 계산하지 않는다. | 이미지·가림·shape·순서·scale 변화 시 stale 검사 거절. |
| 선택 텍스트·클립보드 | 임시 복사를 얻는 양쪽 경로가 서로의 snapshot/답을 소비하거나 복원할 수 있었다. 한 요청만 허용, 최초/백그라운드 읽기/main 응답 사이 changeCount 대조, 원격·기존 개인정보 marker·lock/secure input·front app·사용자 입력 보호, 완전한 snapshot만 사용. 처음 확인된 AX 필드는 실제 읽기·복원 직전에도 다시 대조한다. 모니터가 생성되지 않은 경우 probe를 거절하고 미확인/취소 copy의 기존 내용을 덮어쓰거나 과거 앱 출처/Copy Rule로 기록하지 않는다. | 모의 board의 changeCount·private marker·필드 변경·원본 복원 실패·새 내용 보존·오래된 provenance 삭제. |

## 확인한 것과 남은 한계

- `git diff --check` 및 Git 이력과 누적 bundle 복원은 검증한다. 20개 추가 XCTest는 실행 전 소스이고 macOS CI, 로컬 빌드/시험, 실제 장치·파일·다른 앱 프로세스는 미검증이다. 제품 설치와 릴리즈, main 병합 없음.
- App Rest에서 PID별 중복 조회와 상태 전이는 개선했으나 서로 다른 N개 앱에서 전체 process table을 각각 조회하는 비용 및 잠금 안의 kernel call은 실측 후 공통 graph snapshot의 후보이다. PID birth 확인→OS 신호의 원자성을 보장하지 않는다.
- Lid Awake의 수정은 앱 쪽 IPC lifecycle이다. 실제 helper에서 pmset이 오래 반환되지 않을 때 watchdog의 지연 가능성, IORegistry SleepDisabled 속성이 없을 때의 의미, 실제 SleepDisabled 복구·SMC·팬·배터리 안전성은 실기와 CI 없이 다시 설계하거나 변경하지 않았다.
- nettop 취소 시 현재 blocking subprocess를 강제로 중단하는 것은 아니다(기존 runner 제한 시간 내 반환). 중복 호출 억제이며 속도·배터리 개선 실측 수치가 아니다.
- 로컬/원격 파일 이름 버전 확인→경로 변경/삭제가 원자적 CAS는 아니다. 실패 중 부분 staging의 신원은 copyfile API 한계로 완전히 입증되지 않으며 기존 exact UUID와 폴더 신원에 의존한다. 같은 볼륨 network rename의 mtime/size fallback, cross-volume xattr/resource fork/ACL 데이터 동일성, WholeFileNames NFC/NFD hardlink 및 exclusive rename/부분 열거 오류는 남은 검토 후보다.
- macOS 일반 pasteboard에는 신뢰 가능한 writer PID가 없어 같은 앱 background/unmarked copy를 완벽히 구별할 수 없다. changeCount 검사와 restore는 원자적이지 않고 최초 AX field를 제공하지 않는 앱도 있다. 생산 환경 화면/실제 clipboard 검증 및 실패 시 안내가 필요하다. Carbon fixed-event ID로 등록이 변경된 뒤 큐에 남은 이전 hotkey callback도 후속 검토 후보다.
- 권한 있는 Mac relay가 사용자의 승인 범위인 별도 `astra/9.21-max-pass4`만 게시한다. 1~3차 Duet 인계 ZIP·기존 브랜치·main에는 손대지 않는다.
