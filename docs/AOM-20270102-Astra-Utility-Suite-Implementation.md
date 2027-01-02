# AOM 범용 유틸리티 8종 구현·인수 명세

2027-01-02 · Astra 6.2 Max 팀 · 기준 824bce48215821a1037907ac915a48bd168b035d · 독립 브랜치 astra/aom-utility-suite-20270102

이전 Oracle Ghidra 보관 자료와 Apple 공식 API로 작성한 통합 명세 8종을 AOM의 기존 도구에 연결하여 구현했다. 다른 작업의 main·Duet·pass4/5를 변경하지 않았다. 기능 추가는 원래의 정적 소스와 기존 API 계약을 바탕으로 한 독립 구현이다. 디컴파일 코드를 복제하거나 타 앱과 실제 동작이 동일하다고 주장하지 않는다.

## 실제 사용자 기능과 검증 범위

|기능|사용 위치 및 동작|백엔드 안전·효율|검증해야 할 경계|
|---|---|---|---|
|U1 클립→첨부파일|Clipboard 항목 Save as File / Drag as File; 이미지 PNG/JPEG 및 텍스트 지원 포맷, 사용자가 선택한 파일 이름 또는 수신 앱의 AppKit file promise|명시적 선택, 열람용 ID·revision·잠금·보호 상태 재검증, 글로벌 2-worker 제한, 16개 항목 제한, NSFileCoordinator로 수신 목적지 조율, 새 파일만 생성, 일반 pasteboard 덮어쓰기 없음|지원하지 않는 앱은 수동 Save; 드래그 수신 앱 실제 호환성·보안 marker/잠금 변화·실제 파일 약속 콜백은 macOS 검증 필요|
|U2 덮어쓰기 전 비교|실제 Files 복사/이동 충돌 확인의 Compare 버튼; 정해진 소스/대상 메타데이터 및 콘텐츠 동일/달라짐/판단 불가, 지원 텍스트 diff와 제한된 이미지/PDF 첫 페이지|기존 리뷰 승인 stamp 유지, resident no-follow 파일/byte stream과 시간·크기 제한; 승인 전 변경 감지, 비교 창의 Keep Both 기본; 원본 전송 리뷰 따로 유지|대량/원격/클라우드·파일 유형 미지원 unknown, 서버 측 atomic compare-and-mutate 미보장; 실물 충돌 및 미리보기 UI 확인|
|U3 다운로드 출처|Files 단일 파일의 Download Source, 다운로드 완료 알림, 런처 검색|기존 WhereFroms 메타데이터만 제한적으로 읽기, HTTP(S)만, userinfo 제거, 기본 query/fragment 제거, 민감한 원 URL 별도 확인 복사, 파일 exact version 재확인, 자동 URL 조회 없음|원본 기록 누락/위조/서명 URL일 수 있음. 출처 인증 아님; 전체 URL 선의 보장 없음. 외부 사이트는 사용자가 열기를 선택할 때만|
|U4 공유용 사본|Check Submission Prepare Copies, Annotation Save 메뉴 Prepare Sharing Copy, 런처 Prepare Sharing Copies|명시적 로컬 정적 이미지 → 새로운 full-size oriented PNG. 64 MiB/48MP 상한, cloud-only/비로컬·alias·symlink 거절, 원본·출력 stamp 및 exact byte/decode/known tags 검사, 0600 exclusive stage와 no-replace publish. 선택 이미지/출력 용량·규격 결과. Annotation은 실제 export preview와 약한 가림을 제외한 OCR/private text/face advisory, 편집 revision·sheet·lock 취소 fence|원본 레이어 불변, 새 PNG만; PDF/Office/영상/애니메이션은 미지원으로 표시. EXIF GPS/time/device/기타 알려진 키 검사만 보장, 전체 XMP/MakerNote/ICC/숨은 정보·얼굴·글자를 완전히 제거한다고 주장하지 않음. PNG/HDR/색 정확성·실기 메모리/취소 및 파일 시스템 지원 검증 필요; 선택한 동기화 폴더는 OS가 동기화할 수 있음|
|U5 OCR 검토 후 복사|Capture 메뉴 / 런처 Review Text Before Copying; 선택 영역·인식 문구·줄 박스/수치 확인, 명시적 Copy|기존 빠른 OCR 경로 그대로, 현재 clipboard generation과 승인 후 재검사, 인식·검토 중 화면/권한 변화 취소, 로컬 처리/기록·자동 전송 없음. Vision 근거와 독립 Live Text 결과 구분|낮은 confidence·숫자 검토는 정확성 보장이 아님. 외부 화면 공유 정책은 macOS에 좌우됨; 실제 OCR 및 permission change 시나리오 CI/실기|
|U6 추출 거절 이유|System Tools Eject의 기존 메뉴가 식별한 볼륨 목록·실제 오류/다시 시도/Tasks를 한곳에 표시, 런처 Eject Diagnostics|기존 NSWorkspace 비강제 추출 API 및 실제 결과·재확인, 대상 장치/마운트 ID pin, 진행 중 AOM 전송·백업 root와 일치할 때 관련성만 제시, Eject All 명시 확인|일치 작업이 실제 거절 원인이라는 의미 아님. 외부 앱/프로세스 원인 확인 불가, Apple 안내 제공. force/root/kill/전체 fd 감시 없음. macOS API 성공·실제 unmount 둘 다 확인될 때만 완료. 실제 외장 장치 검증 필요|
|U7 단축키 실행 이유|Diagnostics의 Explain this shortcut 또는 런처; 선택 Launcher/Quick Entry/저장 자동화의 registration, 스코프/권한/실행 이벤트 표시|기존 dispatch만 20초·100행 일시 진단; generation, lock/권한 상실/닫기 지움, 일반 입력/텍스트/클립보드/창 제목·키 코드 기록 없음, 자동 재할당 없음. 선택된 자동화는 진단 중에도 실제 작동할 수 있다고 안내|타 앱이 입력을 소비했는지 알 수 없음. 기존 권한 체크와 실제 실기 입력 동작·race·실행 정책을 검증|
|U8 포트·연결·트래픽|Network Connections 내 Connected / Listening / Recent Rate; 앱·PID·port/address 검색, PID+start 일치한 모드 간 drill-down, 관측 시각 및 sample window|기존 nettop/LocalServers/AppTraffic 경로, 실제 TCP bind 주소/Loopback/Wildcard/Specific/Unknown, 기존 사용자가 켠 별도 알림 유지. 보이는 선택 모드만 조회, 타 화면과 AppTraffic 및 LocalServers 읽기 공유, PID 재사용·partial output 방어. 별도 프로브/packet capture/자동 kill 없음|bind 주소는 노출 여부가 아님. 연결 시작 방향/특정 인터페이스/실제 방화벽/공개 인터넷 도달성 모름. 다른 사용자 및 보호 프로세스·실패한 fd 조회는 미관측. 앱 전체 rate를 포트에 배분 안 함. 실제 nettop 형식과 IPv4/v6 kernel 구조 및 UI visibility 검증|

## 진입점
- Clipboard 항목 메뉴: Save as File…, Drag as File…
- 파일 이동/복사 질문: Compare…
- 파일 메뉴·다운로드 알림·검색: Download Source
- Check Submission / Annotation export menu / 검색: Prepare Sharing Copies
- Capture menu / 검색: Review Text Before Copying
- System Tools Eject / 검색: Eject Diagnostics
- Diagnostics drawer / 검색: Explain this shortcut
- Network Connections 기존 항목: 3모드 및 앱 프로세스 단위 이동

새 상시 백그라운드 모듈이나 8개의 별도 기본 탭을 추가하지 않고 위의 기존 노출 지점을 사용했다. 진입점·메뉴 이름의 검색 키워드 및 사용자 설명을 업데이트했다. 공통 AOMVerb 80개 기존 action-contract 표/순서와 정적 비교 일치; Swift 실행 시험은 하지 않았다.

## 검증
- 모든 신규 기능에 합성 XCTest 테스트 소스를 작성/기존 테스트 계약을 갱신했다. 테스트 실행이 아니라 소스 추가이다.
- 두 specialist의 작업은 별도 worktree에서 개별 커밋 후 통합했다. 상대 변경의 U4/U8을 교차 정적 검수하고 명확한 문제는 추가 커밋으로 수정했다.
- macOS CI에서 우선 전체 컴파일+기존 테스트+신규 테스트, 그다음 파일 약속 수신 앱, 실제 Vision OCR/Screen Recording/TCC, 디스크 마운트/unmount, 실제 nettop/IPv6 및 윈도우 가시성, Annotation 방향/ICC/HDR·긴 파일 이름, 외부 화면 공유 상황의 UI 검증. 모든 destructive 경계는 합성 fixture 및 별도 테스트 장치에서만 수행.
- 이 branch에서는 기존 실사용 데이터·계정·포트에 접근하지 않았다. 사용자 환경의 로컬 빌드·테스트·설치·릴리스·배포도 수행하지 않았다. 미실측 성능 향상 수치 및 완전한 개인정보 정리·인터넷 도달성·타 앱 원인 확인을 주장하지 않는다.

## 전달
기존 audit branch에서 새 feature-only 브랜치로 분기. 824bce4 이후의 증분 bundle로 해당 기준 커밋을 가진 저장소에서 복원할 수 있다. 대상은 refs/heads/astra/aom-utility-suite-20270102 한 개. 기존 원격 브랜치가 다른 계보거나 같은 이름에 별도 작업이 있는 경우 force push 금지. GitHub CI/게시 결과는 이 문서 범위 밖이다.
