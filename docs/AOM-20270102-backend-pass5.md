# Astra Max AOM 백엔드 5차 검수·수정 명세
2027-01-02 · 8f73b28c47fce39357e314d7b354e38ea03d8dc4 기준 · astra/9.21-max-pass4의 후속 fast-forward
기존 1–3차 전달본, main, 설치 앱과 다른 에이전트 작업은 변경하지 않음.

## 5차 완료 범위
3개 AOM 병렬 검토 범위(리드/런타임/파일·REA)로 정적 근거가 분명한 문제를 코드와 회귀 테스트 소스로 수정했다. 독립 runtime self/cross-review 결과에 따라 권한 watcher의 Combine 발행 시점 및 browser partial-read 문제를 추가 수정했다. 13개 코드 커밋, 34개 코드·테스트 파일(+1169/-147), 신규/추가 테스트 메서드 25개를 작성했다. 이 수치는 문서 커밋을 제외한다. 실행 테스트 수가 아니다.

|영역|확인한 문제|변경 및 검증 기준|커밋|
|---|---|---|---|
|권한 상태 갱신|잠금/화면 수요 변경 중 blocking read가 중복 실행되거나 낡은 결과 표시|실제 IPC 완료까지 공유 슬롯 유지, demand generation, 발행된 activity 값으로 정확히 unlock 재시작; synthetic 공유/재시작|7ea8297,b06e79b|
|Vault|unlock/lock 중 비동기 확인이 뒤늦게 갱신, 삭제 계정 조회와 실패 캐시|unlock epoch·실제 존재 계정 구분, 읽기/수정 경합 차단, 잠김 시 UI와 내용 비우기, 통제된 fake keychain 등 실제 비밀 접근 없음|c987a79|
|Scenes|루트 외 trailing slash를 임의로 합쳐 URL 구별 실패, 명시된 incognito가 복구 증거가 됨, 반복 PID 전체 그래프, 현재 window 목록 실패 후 stale 사용|RFC 9110 §4.2.3에 맞춘 루트 slash만 정규화, 명시적으로 private 표시된 Chromium 탭 제외, shell graph 공유 및 launch identity 확인, disconnected display retryable, partial/malformed browser read는 복구 실행 거절. Safari scripting에서 private 상태 불명은 잔존|393de93,b747a04|
|공통 Process runner|출력 cap/EOF 불명 상태가 구조화된 결과를 정상처럼 전달|stdout/stderrIncomplete 신호 및 bounded drain, git status 필수 porcelain header 검사, network/app traffic/bluetooth/browser partial result를 완전한 관측으로 쓰지 않음|ed31a70,b747a04|
|단축키|Carbon 기존 콜백이 등록 변경/off 후 뒤늦게 새 명령 실행|등록별 고유 event id/활성 registration 검사, 실패한 재등록은 기존 성공 바인딩 유지|82d10ca|
|OCR|distinct key의 maxInFlight 우회, timeout/cancel 직후 아직 동작 중인 실제 Vision 작업이 중첩|활성 최대 12 pipeline, 대기 distinct 24, 중복 키 공유; 실제 완료까지 슬롯 유지. LiveText analyzer 최대 6 별도 제한; 초과 시 Vision fallback. 상세/instant/phone/table gate 통합(전체 Vision 시스템 상한이라는 뜻 아님)|0235db4,ddc5c0c,fed48b0|
|화면 캡처|토폴로지 무효화 후 오래된 목록 재게시, 목록/제외 정보 다른 세대, 권한 회수 후 새 capture|topology/version 및 snapshot pair, 새 목록의 역전 금지, 실제 capture 전후 권한 확인, stale 시 재시도 필요; OS 호출 중 경합의 원자성은 보장하지 않음|81975fa,2b72301|
|파일명 Unicode 복구|동일 inode를 별도 저장명 hardlink에서 alias라고 오인, rename 덮어쓰기·열거 오류 누락|저장된 raw byte 이름 증거, exclusive hop 및 정확 stage rollback, 오류 명시·symlink leaf 비순회. filesystem CAS 부재 및 원격 볼륨 지원성은 잔존|931437b|

## 범위와 증거
기준 tree의 AOMCore, AllOfMacOS/Services, AllOfMacOS/Models, AOMMain, AOMMenuBarNative, Extensions, HardwareHelper, XPC 내 소스(.swift/.m/.mm/.h/.c/.cpp) 885파일·192,387 물리줄·125 경로군을 기계 인벤토리했다. 재사용 모델/뷰 포함, 일반 AllOfMacOS/Views·테스트·CI 지원코드 등은 이 집계의 대상 외이다. 실제 경로 분류는 별첨 TSV:
- 5차 변경·검수 19파일(기준 소스 범위), 이전차 수정 이력 48파일, 이번 변경 외 특정 경로 정적 확인 17파일, 나머지 801파일은 인벤토리/lexical 표식.
- async/I/O/state/timer/permission/process 표식은 검색 패턴 결과로 실제 결함이나 안전 인증이 아니다. 각 파일의 모든 줄을 사람이 정밀 검토했다는 뜻이 아니다.
- 이전차 변경은 0a4f7655..8f73b28 diff에서 확인, 5차 수정과 경로 확인이 중복되면 변경 분류 우선. 특정 기능/경로 외의 세부 조합은 미검증. UI 편집 파일 1개 및 테스트는 이 분류 밖에서도 포함됨.
- 정적 diff 검토 및 Git whitespace 검증만 실시. 사용자가 정한 로컬 AOM 빌드/시험 금지에 따라 XCTest 컴파일·실행, macOS CI, 서명/DMG/설치, 실기 권한/hardware, benchmark 전부 미실시. 성능 향상률의 실측 주장 없음.

## 우선순위 높은 미해결 및 다음 검증
1. 기존 XPC ScriptRunnerClient/ScriptRunnerMain의 interruption/watchdog 이후 OS 작업이 지속되는 경로, Script Runner 지원성 및 permission watchdog의 실제 IPC latency는 별도 설계/fixture 필요. 아직 확정 결함이라고 단정하지 않음.
2. Safari/브라우저 private mode 불명과 부분 목록의 개인정보 기준은 NormalWindowTabReader의 보수적인 별도 경로와 통합을 검토. 기존 Scenes의 지원 대상이 달라질 수 있어 별도 검증 필요. Finder/documents restoration의 unknown 목록 정책도 향후 상태 모델 개선 대상.
3. 공통 ProcessRunner 사용자 전체의 incomplete 신호를 각각 적용했는지 read-only audit/fixture 확대, cap와 실제 EOF 경계 의미 보존. stderr cap는 진단용이라 모든 명령을 일괄 실패로 바꾸지 않음.
4. 파일 이름 경합·symlink 경계, 기존 copy/remote check→mutation, 물리 폴더 이동에서 atomic CAS 부재, hardlink/네트워크 볼륨 API 호환, cross-volume 확장속성/ACL/resource fork 바이트 검증 남음.
5. OCR 슬롯 대기/취소·정지 후 재개·permissions, Carbon 실제 이벤트 전달, 화면 토폴로지/권한 변화, Vault 생체인증, AX IPC 시점은 macOS CI와 실기에서 우선 확인. 기존 테스트도 전체 회귀 실행 필요.
6. UI/UX 개선 신규 기능은 별도 통합 명세에 8개 제안. 40개 보관 앱 REA 보고서 및 39개 저장 완료 표시 폴더 확인, 일부 stub의 제한 명시. 직접 확인한 Ghidra 행의 외부 API 참조와 Apple 공식 계약, 현재 AOM 기능의 소스 차이를 별도로 구분하며 경쟁 제품 동작/인식 정확성을 단정하지 않는다. 신규 기능 코드의 구현은 이번 범위에 포함하지 않음.

## 전달 계약
현재 브랜치 이름 astra/9.21-max-pass4 유지. 사용자가 승인한 해당 신규 브랜치의 이전 원격 기준 SHA만 증분 bundle prerequisite로 사용. 기존 원격이 이 base와 다른 경우 강제 업데이트하지 말고 비교한 후 별도 조율한다. 이 문서 자체는 원격 게시/CI 완료를 주장하지 않는다.
