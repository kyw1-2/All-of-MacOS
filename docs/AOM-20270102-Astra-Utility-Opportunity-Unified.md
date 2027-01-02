# AOM 9.20 계열 범용 유틸리티 통합 수정명세
2027-01-02 · Astra Max 독립 검토 · 기준 소스 `8f73b28` · 신규 기능은 제안, 미구현

## 1. 결론과 범위

새 페이지/상시 감시 프로세스를 늘리기보다 기존 기능의 마지막 1~2단계를 줄이는 여섯 작업과 기존 기능의 통합·진단 개선 두 가지를 권장한다. 특히 **클립보드→첨부파일**, **실제 충돌 화면에서 변경 내용 비교**, **다운로드 출처 복구**는 일상 빈도가 높고 기존 모듈 재사용 가능성이 크다. 기능마다 기존 메뉴의 문맥에 맞는 동사를 추가하고 런처 검색에서 도달할 수 있게 한다. 전용 대시보드·설정 탭·HUD·상시 폴링을 새로 만들지 않는 것이 기본이다.

기존 기능 재검증: 9.7 Check Submission, 9.8 File Reminders/Copy with Source/중복 URL 탭/Receipt Rows, 9.11 Pictures as Steps/CSV for Excel/텍스트 합계, 9.4 Save What's Open/Copy Table, 9.5 전체 파일명 검색/다운로드 알림, 현재 BatchRename/WindowNeighborFocus/ScreenFind/파일 약속 드롭 수신을 이미 확인했다. 위 기능을 새 기능으로 중복 추천하지 않는다. 9.12에서 폐기된 Dock 미리보기/종료 키 가로채기/서버 감시 등도 재도입하지 않는다. 근거: README, CHANGELOG, `docs/removed-9.12.0.md`, `AOMExtras.swift`, `AOMFeatureDirectory.swift`, `SystemToolsCatalog.swift` 및 실제 아래 소스.

### REA/Ghidra 조사 증거의 수준

Oracle 기존 서버에 사용자가 허용한 SSH 경로로 읽기 전용 접속했다. `/data/work/rea/aom40-1214/AOM-40-Ghidra-REA-20261214.md`, `evidence.json`, `apps.json`, `full/` 목록과 지정된 기존 Ghidra 내보내기 행을 직접 확인했다. 40개 앱 명세, 20개 바이너리 해시+API 대조 항목, 39개 완료 표시가 있는 전체 내보내기 폴더를 확인했다. 일부는 9개 행뿐인 런처 스텁이므로 모든 앱의 전 기능 디컴파일이 완료됐다는 뜻은 아니다. Ghidra 12.2/REA 7.1.0이라는 버전은 기존 보고서의 기록이다. 이 패스에서 새 분석 DB를 만들거나 앱을 실행하지 않았다. 아래 주소에서 특정 외부 API 문자열이 실제 성공한 저장된 의사코드 행에 존재함을 확인했다. 이 증거로 호출 빈도, UI 실행 결과 또는 전체 기능의 독점 구현을 추론하지 않는다. 분석 결과를 그대로 옮기지 않고 공개 API와 AOM의 별도 구현 계약으로 설계한다.

|증거|실제 저장 행 (Oracle corpus 기준 상대경로)|관찰|
|---|---|---|
|R1 PastePal| `full/29/0004000.tsv.gz` 1000d9cc8; `0009100.tsv.gz` 1001e4600|changeCount/writeObjects, pasteboardItems/writeObjects|
|R2 Yoink| `full/31/0001300.tsv.gz` 10004e644; `0000700.tsv.gz` 1000273e4; `0000200.tsv.gz` 10000cdc8|NSFilePromiseReceiver, bookmarkData, draggingEnded|
|R3 ForkLift| `full/33/0022700.tsv.gz` 100491280; `0019900.tsv.gz` 1003fd7c8|NSFileCoordinator, resourceValuesForKeys/NSURLVolumeIdentifierKey|
|R4 AppCleaner| `full/34/0000000.tsv.gz` 100001d34|NSFileManager/enumeratorAtURL|
|R5 TextSniper| `full/25/0000100.tsv.gz` 10000724c, 100007874|VNRecognizeTextRequest, customWords, usesLanguageCorrection, recognitionLanguages|
|R6 Shortcat/Homerow| `full/38/0001200.tsv.gz` 10004df14; `full/39/0000500.tsv.gz` 100013870|AXObserver, AXUIElement (참고만, 신규 접근성 감시 기능 필요 없음)|

`full/*/target` 해시/행 수 및 12/14 보고서가 맞는 저장본을 기준으로 삼았다. 예: Yoink SHA-256 d657dbb2a7ab…, ForkLift 534fe881bfb4…, PastePal 61bc7757cb47…, TextSniper 676cd8ae3fe0…. 보관본 중 제품 버전 미확인 앱은 현재 판매 버전이라 부르지 않는다. 기존 REA corpus를 확인한 것이며 라이브 UI 시험은 별도다.

## 2. 추천 순서

|순위|기능|일상 가치|예상 복잡도/우선순위|필요 권한|
|---|---|---|---|---|
|1|클립을 파일로 첨부|복사한 그림·문구를 저장하지 않고 문서 제출/메일/업로드|중/P1|사용자 선택/드롭만|
|2|바뀐 파일을 비교하고 덮어쓰기|같은 이름의 다른 파일을 실수로 덮어쓰지 않음|중/P1|선택 파일 읽기|
|3|이 다운로드가 어디서 왔는지|원본 사이트/자료 출처를 즉시 되찾기|하/P1|선택 파일 메타데이터 읽기|
|4|공유용 사본 준비|제출 규격+개인정보 노출 체크를 한 번에|중/P1~P2|사용자 선택 파일/저장 위치|
|5|화면 글자 검토 후 복사|금액·전화번호·파일명 등 오인식 바로잡기|중/P2|기존 화면 캡처 권한|
|6|디스크 추출 실패 설명|USB/외장 SSD 사용자를 위한 오류 원인·다음 행동|하~중/P2|기존 볼륨 읽기, 추출 명령은 명시적|

|7|단축키 동작 설명|충돌·의도와 다른 명령이 실행되는 원인 파악|중/P2|기존 등록된 AOM 이벤트만|
|8|연결·포트 통합 보기|내 앱의 수신 대기·현재 연결·트래픽을 함께 파악|중/P2|기존 권한과 조회 범위만|

복잡도는 표준 API를 재사용하는 상대 분류이며 예상 개발 시간의 보장은 아니다. U1~U4가 범용성 우위다. U7/U8은 새 독립 앱이 아닌 기존 화면을 개선하는 보완이며 새 모니터의 도입을 전제하지 않는다.

근거 등급: A=직접 재확인한 저장 디컴파일 행/API 문자열(실행·완성 기능을 입증하지 않음), B=Apple 공식 API 및 지원 문서(플랫폼 계약; 장치별 동작 미검증), C=현재 AOM 소스에서 확인한 기능/누락 지점(정적 관찰), D=새 UX 가치와 구현안(가설, 사용성 검증 필요). U1/U2/U4/U5는 A+B+C+D, U3/U6는 인접 A에 B+C+D, U7/U8은 B+C+D 중심으로 분류하며 타 앱의 해당 기능이 확인됐다고 주장하지 않는다.

### U1 · 클립→첨부파일 (P1)

- **문제**: 앱이 텍스트/이미지 붙여넣기는 받지만 사용자가 파일 첨부를 요구받으면 Preview/TextEdit 등으로 저장 후 다시 찾아야 한다. 예를 들어 메일 PDF가 아닌 선택된 스크린샷 PNG, 신청서의 UTF-8 TXT를 2~3단계 안에 첨부한다.
- 기존 제품: `AllOfMacOS/Views/Clipboard/ClipActionList.swift:197,367`은 Share에 파일 URL은 URL로, 이미지는 NSImage, 텍스트는 문자열로 전달한다. `FilesShelfPanel.swift:433,1047`에 **받는** NSFilePromiseReceiver 구현이 이미 있다. 이를 다시 구현하지 않고 클립 이력에서 **보내는** 파일 약속/사본 저장을 추가한다. macOS Preview/일반 앱 Save As는 현재 클립에서 특정 파일 저장 가능하지만 과거 이력 여러 건을 직접 파일 첨부하는 흐름과 다르다.
- UX: Clipboard 메뉴 "Save as File…", "Drag as File" (기존 파일 드래그와 구별되게 아이콘·툴팁). PNG/JPEG(이미지 호환 시), UTF-8 TXT/Markdown(텍스트), URL은 사용자 지정 TXT만 우선; 기존 실제 파일 항목은 그대로 쓴다. 대량 내보내기는 명시적 선택. 저장 대화상자에서 이름/형식/예상 파일수 표시. 사용자의 목적지 앱이 파일 약속을 지원하지 않으면 "Save as File" 대안. 원본 클립은 변경하지 않는다.
- 설계: `ClipActionList.Page`에 공용 verb; `ClipboardStore`에서 UUID/contentVersion+보호 상태를 읽고 불변 `ClipExportIntent` 생성. 명시적 저장은 기존 `AOMFileSlot.nameNew` / 작업 큐로 새 파일만 완성 후 공개. 드래그는 `NSFilePromiseProvider`+delegate의 private queue 실행, 정확히 1회 completion, 파일명은 제어문자/구분자 제거한 단일 leaf, 선택 이미지 원래 UTI/실제 bytes 확인. Promise를 받는 쪽의 실제 지원은 macOS와 대상별 테스트. 이미 알려진 file URL 제공 경로와 분리. 모델에서 일반 pasteboard를 읽거나 바꾸지 말 것.
- 보안: 잠금/민감/기밀 클립은 드래그 대상에서 제외, 보호 상태 사후 변경 시 실패; 임시 파일은 앱 전용 0700 폴더/0600, 생성된 것만 정리, 로그에 내용/파일명 금지. 일반 텍스트에 비밀이 섞일 수 있으므로 명시적으로 export할 클립을 보여준다. 원본 삭제·자동 메일 전송·웹 요청 금지.
- 수용: 합성 이미지, 한글 텍스트, 여러 이름 충돌, 클립 변경/삭제/잠금, 드래그 취소/지원하지 않는 수신 앱, 동일 파일명 재생성, 쓰기 실패, 큰 클립 취소. 원본 이력과 일반 pasteboard changeCount 보전. 사용자가 승인한 출력만 남고 실패 결과가 성공이라고 뜨지 않는다. 메일/브라우저/Finder 대상은 격리한 테스트 파일로 호환 확인.
- **근거** R1 보드 변경 세대, R2 파일 수신 약속과 드래그 생명주기; 이 앱들이 같은 outbound 기능을 제공한다는 증거는 아니다. [Apple NSFilePromiseProvider](https://developer.apple.com/documentation/appkit/nsfilepromiseprovider), [NSPasteboard.changeCount](https://developer.apple.com/documentation/appkit/nspasteboard/changecount?changes=_1).

### U2 · 실제 복사/이동 충돌에서 파일 비교 (P1)

- **문제**: 같은 이름의 강의자료/보고서/사진이 있을 때 “Replace”와 “Keep Both”만으로 어느 것이 최신 내용인지 판단하기 어렵다. 독립 비교 도구를 띄웠다가 원래 충돌 화면으로 돌아오는 마찰을 제거한다.
- 기존: standalone FileCompareView/FolderCompareView와 `AOMCore/Services/Files/FilesDualPane.swift:134,265` 리뷰 및 작업 확인, 4차 개선의 `Review.sources`/ `Review.destinations`/ `Review.folderIdentity` (이후 `FilesTransferJob.sourceVersion`·`destinationVersion`)가 이미 존재. 새 비교 엔진보다 리뷰 테이블과 기존 FileDiff/이미지 비교를 연결한다. Finder의 이름 충돌 선택 및 “최근 수정일”과 달리 내용이 같은지 명확하게 표시하는 흐름이다.
- UX: 충돌별 source/destination 이름·수정일·크기·종류, 상태 "같은 바이트", "달라짐", "확인 못함"; 누르면 지원 형식(텍스트/이미지/PDF) 기존 비교 화면, 폴더/클라우드 전용은 먼저 확인 대상과 한계를 설명. "Keep Both" 기본, "Skip", 기존 Replace 명시적 선택. 여러 충돌이면 공통 선택 적용 전 각각의 분류를 요약. 동일 내용이라도 원본 자동 삭제·병합 금지.
- 설계: `FilesDualPanePlan.Review`의 두 정확한 stamp를 전달하는 `ConflictInspection` 값 타입; `AOMFileCopy.verifyContents`의 제한적 로컬 regular-file 경로 재사용. 동일 크기만 같다고 판단하지 않는다. 백그라운드 비교 제한(동시 1~2, 1 MiB 스트림, 사용자 요청 최대 시간/크기·취소); cloud hydration 없이 unknown. 기존 `task.ask`는 리뷰 지속, 비교 후 이름/mtime/ctime/inode/kind 재대조. 변경되면 비교 무효화하고 갱신. 파일 열기/Quick Look는 시점 계약 명확히.
- 보안: symlink/특수 파일/권한 없음/마운트 변경 시 unknown, 경로 전환 시 다른 항목을 읽지 않음, 원격 파일 자동 다운로드 없음. 최종 commit은 기존 승인/안전 전송의 재검사를 계속 적용; TOCTOU 미완전 제거를 정확히 기록.
- 수용: 두 동일 파일, 같은 크기/mtime이지만 바이트 다른 파일, 열어둔 비교 중 재저장, 외장/디렉터리 교체, 권한 거부, 취소와 여러 건. 확인화면의 판단과 실제 버전이 일치하거나 변경 경고. 파일 바꾸는 행동은 최종 명시 승인 후에만.
- **근거** R3의 경합/파일 리소스 정보 API 관찰, 기존 REA 보고서 ForkLift 전송 큐 분리 원칙. [Apple NSFileCoordinator](https://developer.apple.com/documentation/foundation/nsfilecoordinator) (필요 시 로컬 조율에만, 다른 프로세스/네트워크 전역 lock 보장은 아님).

### U3 · 다운로드의 출처 다시 열기 (P1)

- **문제**: 지난주 받은 PDF가 어떤 사이트/글에서 내려받은 것인지 다시 찾아야 한다. 검색부터 수작업으로 반복하는 대신 해당 파일에서 한 번에 후보를 얻는다.
- 기존: `AOMCore/Services/FolderRules/FolderRulesFileInfo.swift:172,182,289` whereFroms xattr 파서와 다운로드 host 조건, `AllOfMacOS/Services/Extras/DownloadNotice.swift:134` xattr 존재 판정이 있다. Text Actions의 Copy with Source(선택 텍스트 출처)와 ItemLinks(사용자 연결)는 다른 기능. Finder Get Info/Spotlight가 같은 정보를 표시할 수 있으므로 새 데이터 수집을 하지 않고 브라우저 열기·출처 복사·다운로드 알림 바로가기를 제공하는 작은 편의 개선으로만 평가한다.
- UX: Files 최근 다운로드/드롭 선반/파일 통합 메뉴의 "Download Source…" 및 완료 알림의 "Open Source"; 일반 URL이 1개면 호스트와 안전한 주소를 보여주고 즉시 복사 또는 열기. 여러 주소는 다운로드 직접 링크/참조 페이지 후보를 구별할 근거가 없으면 "Metadata URLs" 순서대로 표시한다. 출처가 없거나 링크가 아니면 표시하지 않거나 "출처 기록 없음".
- 설계: 기존 `FolderRuleMetadata.decodeWhereFroms`와 제한된 nofollow getxattr를 읽기 전용으로 재사용, 파일 stamp 확인. `SourceCandidate(value, kind, evidence)`, URLComponents http(s)만, userInfo·query·fragment 기본 제외, 제어문자/말줄임 오해 방지. URL이 바뀌는 경우 명시적으로 "cleaned" 표시; 원 URL이 반드시 필요한 서명 링크는 선택적으로 민감정보 경고 뒤 확인·복사 가능. 기존 링크 라우터 검토 후 호출, 단 자동 열기/GET/preview 없음.
- 보안: 메일 제목/송신자 주소 같은 임의 메타데이터는 URL로 변환하지 않는다. 메타데이터는 위조/원래 아닌 링크일 수 있어서 출처 "기록"이지 검증된 저작권이나 진본 인증이 아님을 표시. private·loopback 명시적 열기는 일반 AOM 링크 정책 적용; 원 토큰을 로깅하지 않는다; 인덱싱/전송 없음.
- 수용: 표준 plist URL, 빈·깨진 xattr, 이메일/제어문자, 비-HTTP, 자격증명 포함, 서명 쿼리, 클라우드로만 있는 파일, 교체된 URL. 읽기만으로 파일/클립보드를 변경 안 함. 사용자가 선택한 열기/복사만 실행.
- **근거** [Apple kMDItemWhereFroms](https://developer.apple.com/documentation/coreservices/kmditemwherefroms), [NSMetadataItem](https://developer.apple.com/documentation/foundation/nsmetadataitem). R3 파일 메타데이터 확인은 인접 메커니즘이며 ForkLift의 “출처 복구” 기능을 확인한 것은 아님.

### U4 · 공유용 사본 준비 (P1~P2)

- **문제**: 사진 위치, 파일명, 용량, 개인정보가 포함됐는지 각각 다른 도구에서 확인해야 한다. 제출·상담·수업 자료를 보내기 직전 사본만 정리해서 위험을 줄인다.
- 기존 `AllOfMacOS/Views/Files/SubmissionCheckView.swift:9`, `SubmissionInspector.swift:7`, `FileActionList.swift:62,72`의 Check Submission와 Remove Location, `AOMCore/Services/Files/LocationRemover.swift:72` GPS 제외 필터, FitToSize가 이미 있다. 새 검사 페이지가 아니라 Check Submission 내부 "Prepare Copies…" 흐름. Photos/Preview 개별 메타데이터 제거가 가능한 상황에도 여러 파일 처리·규격과의 연결이 차별점.
- UX: 먼저 "검사 항목: 파일명 충돌, 타입·크기, 알려진 이미지 위치/시간/기기 메타데이터" 상태를 보여줌. 확인된 항목·미검사 항목 분리. 기본은 원본을 지키고 복사본을 준비(실제 전송 X). 사용자가 원하는 옵션만 선택, 이미지 새 파일 생성 후 다시 검사. PDF/Office/영상은 MVP에서 내부 데이터 삭제 지원한다고 말하지 않고 제한 표시. 작업 결과와 실패 파일을 목록 한곳에. Annotation의 출력 메뉴에서도 같은 준비 흐름을 재사용: 이미 가려진 얼굴/텍스트 스캔, 현재 편집 revision의 실제 래스터 export 및 메타데이터 확인. 단순히 기존 가림막이 있다는 이유로 안전 판정하지 않는다. AnnotationEditor+Toolbar의 hidePrivateInfo/coverFaces 및 Output의 flatten/export 경로를 연결; 작업 중 가림막·크롭·원본이 바뀌면 결과 무효화. 원본이나 편집 레이어는 그대로 유지.
- 설계: 기존 SubmissionInspector와 독립 `ShareMetadataReview`; ImageIO가 지원하는 정적 이미지에서 기존 GPS 제거 또는 재인코딩 사본, 필요한 색 프로파일/방향은 보존. 제거 옵션과 실제 사후 검사의 결과를 분리. 중요: Apple 문서의 GPS 제외 플래그는 MakerNote 또는 제조사 고유/custom XMP 위치 정보를 필터하지 않는다고 명시하므로 "GPS metadata excluded"를 "완전한 위치·개인정보 제거"로 표시하면 안 된다. 미확인 metadata family는 unknown. 원본·출력 stamp/format/sample decode 체크, 기존 jobs/slot no-replace, 원본 변경 시 중단.
- 보안: 개인정보 검사를 위해 전체 홈/클라우드를 탐색하지 않는다. 실제 파일 내용에 나타난 이름/얼굴/지번, PDF 숨은 텍스트/첨부/서명은 별도이며 자동 안전 인증 금지. 메타데이터 원시값 로그 금지. 사용자 선택 장소에만 출력.
- 수용: GPS 포함 EXIF, 별도 MakerNote/XMP, 방향/알파/ICC, 애니메이션/미지원 형식, 큰 파일 취소, 동일 이름, 원본 사후 변경. 사본 읽기 확인 및 검사 항목만 결과에 표시. 검사 실패 시 원본과 기존 파일 유지.
- **근거** [Apple kCGImageMetadataShouldExcludeGPS](https://developer.apple.com/documentation/imageio/kcgimagemetadatashouldexcludegps), [CGImageDestination](https://developer.apple.com/documentation/imageio/cgimagedestination). R4의 탐색/확정 분리 및 R3 파일 정보는 인접 패턴, 동일 제품 기능 복제는 아님.

### U5 · OCR 검토 후 복사 (P2)

- **문제**: 송장/수업자료/화면의 작은 숫자나 한영 혼합 글자를 복사하자마자 잘못 입력하면 재작업한다. 기존 일반 OCR의 빠른 복사는 유지하고, 정확성이 중요한 사용자 선택에만 확인 단계를 제공한다.
- 기존 `TextCaptureController.swift:97,107`은 clipboard를 먼저 쓰고 결과 HUD를 표시한다. `TextCaptureHUD.swift:368` 편집 기능, `TextRecognitionEngine.swift:402` customWords, `AOMCore/Services/TextCaptureEngine/TextRecognitionResult.swift:8` 원본 픽셀 좌표 line 정보가 이미 있다. Live Text/기존 TextSniper 패턴 및 AOM HUD와 중복되지 않도록 새 명령은 "Review Text Before Copying" (선택적). 일반 OCR 동작을 바꾸지 않는다.
- UX: 작은 결과 시트에 사용자가 잡은 영역과 줄별 인식 결과를 나란히 표시. 낮은 confidence/패스 불일치가 실제로 있으면 확인 후보 강조(높은 confidence도 틀릴 수 있음). 번호·금액 등 숫자 토큰은 교정 우선순위만 표시, 자동 숫자 보정은 금지. 복사/편집/취소 명시. 화면 촬영/영역 선택 없이 백그라운드 OCR 하지 않는다.
- 설계: 기존 `TextRecognitionResult.lines`와 `OCRPassObservation.confidence`를 활용하되 융합으로 소실되는 신뢰 정보는 해당 줄/후보에만 optional로 확장. Unknown confidence 표시; Vision pass 결과/Live Text가 다른 경우 차이만 보여주며 판단을 강요하지 않는다. 세션에만 이미지를 보관하고 창 종료/권한 상실 시 폐기. 기존 pasteboard 세대 guard를 ReviewIntent에 연결, 중간에 다른 복사를 했으면 확인 없이 덮어쓰지 않는다. 기존 TextCaptureController에 명시적 delivery seam, Capture history에 새 자동 저장 금지.
- 보안: 선택 영역만 로컬 처리, 패시브 HUD에서 인증코드 보호 기존 규칙 유지, 스크린 공유/잠금 화면에서 review 숨기기, 명시적 복사 외 기록/전송 금지.
- 수용: 합성 전화번호/한영혼합/금액/오인식 결과, confidence 미지원, 숫자 수정, 여러 줄 박스 매핑, 취소/화면 잠김/권한 철회/다른 클립 복사. 검토된 텍스트만 전달, 일반 OCR 마찰과 성능 회귀 없음.
- **근거** R5, [Apple VNRecognizeTextRequest](https://developer.apple.com/documentation/vision/vnrecognizetextrequest?language=_6), [VNRecognizedText.confidence](https://developer.apple.com/documentation/vision/vnrecognizedtext/confidence?language=_1), [customWords](https://developer.apple.com/documentation/vision/vnrecognizetextrequest/customwords?changes=_4). 맞춤어를 지원한다는 사실만으로 인식 정확성을 단정할 수 없음.

### U6 · 외장 디스크 추출 실패 원인 표시 (P2)

- **문제**: 추출이 안 될 때 Finder와 Activity Monitor 사이를 돌아다니다가 실수로 강제 추출/앱 종료를 한다.
- 기존 `AllOfMacOS/Views/SystemTools/SystemToolsModel.swift:1689–1700` 이미 Eject All/개별 Eject. 실패 때 일반 메시지로 파일 사용 가능성만 안내한다. 별도 새 추출 기능이 아니라 실패 상태의 후속 조치. Finder가 원인 앱을 안내하는 경우도 있으므로 알려진 AOM 전송 작업 및 실제 증거가 있을 때만 차별성 있다고 본다.
- UX: 실패한 실제 볼륨 이름, macOS 오류/확인 시각, AOM의 진행 중인 복사/백업/편집 작업(검증된 경우), 해당 볼륨 파일이 열린 것으로 확인된 앱 또는 "원인 앱을 확인 못함". “Open AOM Jobs”, "Retry", Apple 안내. 다른 사용자가 사용 중이면 권한 우회/관리자 인증 강요 없음.
- 설계: `DiskTools.volumes()`에서 대상 volume UUID/BSD identity와 mount generation을 pin. 기존 NSWorkspace API 실패 이유를 먼저 사용; 좀 더 정밀한 오류가 필요한 경우 public DiskArbitration의 dissent status 문자열과 code를 정규화한 값 구조; 한 번의 on-demand 조회만. 확인된 AOM 작업이 대상 root를 사용하고 있으면 준비/종료 상태를 명시. 외부 프로세스 전체 open-fd 탐색은 기본 구현에서 하지 않는다(권한 없는 앱·다른 사용자가 원인일 수 있음). Retry 전 볼륨 정체성 재확인. 자동 force unmount/kill/quit 금지.
- 수용: 여러 외장 볼륨, 실제 동일 이름 다른 장치, mount 바뀜, AOM transfer 활성, 권한 부족/원인 불명, 사용자 재시도. 실제 성공 콜백 전 성공 표시 안 함. 고지에 파일이나 타 사용자 프로세스 상세를 로그하지 않는다. 다른 OS 기능과 권한 훼손 금지.
- **근거** [Apple Support: app using disk](https://support.apple.com/en-gb/guide/mac-help/mh27076/mac), [Disk Arbitration guide](https://developer.apple.com/library/archive/documentation/DriversKernelHardware/Conceptual/DiskArbitrationProgGuide/ManipulatingDisks/ManipulatingDisks.html), [DADissenterGetStatus](https://developer.apple.com/documentation/DiskArbitration/DADissenterGetStatus%28_%3A%29). R3 volume identifier의 인접 의미 외 실제 앱 차단 원인 판별 Ghidra 증거 없음.

### U7 · 단축키/자동화가 왜 실행됐는지 확인 (P2)

- 문제: 여러 제스처와 단축키를 사용하다 원치 않는 명령이 실행되거나 설정한 조합이 동작하지 않을 때 원인을 찾기 어렵다.
- 중복 회피: 이미 `AllOfMacOS/Services/Automation/ShortcutConflicts.swift`, `AllOfMacOS/Services/Automation/AutomationRuns.swift`, `AOMCore/Services/GestureLog.swift`, `AllOfMacOS/Views/Shell/DiagnosticDrawer.swift`가 존재한다. 기존 진단 서랍에서 짧은 세션으로 실제 AOM의 인식→규칙/범위→실행 또는 거절 결과를 설명한다. 새로운 전역 키 입력 모니터나 일반 키 배열 수집은 만들지 않는다.
- UX: Diagnostics > “Explain this shortcut…” 선택 → 어떤 AOM 단축키/제스처인지 지정 → 10~20초 동안 사용자가 해당 입력을 재현 → 등록 ID, 스코프, 권한, 중복, 적용 가능한 규칙과 결과가 한 줄씩 나타남 → 기존 설정으로 이동. 타 앱에서 입력을 소비하거나 등록 충돌 원인을 알 수 없으면 “확인할 수 없음”. 자동 재할당/비활성화 금지.
- 설계: GlobalHotKeyManager의 등록 generation과 기존 GestureLog/ActionExecutor/AutomationRuns 진입점을 얇은 `DiagnosticSession` 값 계약으로 연결. 창과 세션 ID, 등록ID, 미리 선택된 chord의 매치 여부, 결과 enum 및 상대 시간만 제한 수집. 입력 텍스트·보안 필드·앱의 일반 키스트로크·클립보드·창 제목을 저장하지 않음. 최대 100행/20초, 화면 잠금/닫기/권한 철회 시 즉시 폐기. 기존 dispatch 동작에 영향 없는 read-only hook.
- 수용: 등록 변경으로 전 세대 callback 폐기, 범위 불일치, 권한 없음, 반복·중복 제스처, 대상 앱 전환, 취소와 timeout; 관찰된 AOM 결과만 표시, 비밀번호 타이핑과 일반 키 입력은 기록 0, 세션 종료 후 자원/레코드 정리. 입력을 실제로 가로채지 않음.
- 근거: C 현재 모듈 및 pass5 hotkey generation 결함 수정. B [Apple NSEvent local monitors](https://developer.apple.com/documentation/appkit/nsevent/addlocalmonitorforevents%28matching%3Ahandler%3A%29)는 현재 앱이 받는 특정 이벤트에 한정되는 계약이며 다른 앱의 원인 관찰 근거가 아니다. [Apple Logger](https://developer.apple.com/documentation/os/logger)의 개인정보 분류 안내를 참고하되 본 진단은 기본적으로 메모리에서만 유지. 외부 앱에 같은 진단 기능이 있다는 REA 증거는 없음.

### U8 · 현재 포트/연결/트래픽을 한곳에서 파악 (P2)

- 문제: “22번 포트는 누가 쓰나?”, “이 포트가 열려 있지만 실제 연결 중인가?” 등을 보기 위해 여러 화면의 수치를 대조해야 한다. 이미 `AllOfMacOS/Services/Network/ConnectionMap.swift` 및 ConnectionsView는 상대 주소·포트·앱·상태, LocalServersModel은 현 사용자 listener, `AllOfMacOS/Services/SystemTools/NetworkThroughput.swift` AppTraffic은 앱별 송수신량을 제공한다. 새 연결 조회 기능이 아니라 기존 세 화면의 일관된 통합/설명 개선이다.
- UX: Network Connections 안에서 “Listening / Connected / Recent rate” 필터를 제공. PID와 시작시각으로 묶인 앱·포트, 실제 관측한 bind address, loopback-only·특정 주소·wildcard 표시, TCP 상태/조회 시각, 수신·송신률의 관측 구간. 부모/시스템 행은 권한/조회 한계 또는 unknown을 함께 표시. listener만 있고 연결이 없으면 사용 안 함이라고 단정하지 않는다. 바깥 인터넷 노출 여부도 네트워크/방화벽/라우터 확인 없이는 미확인. 단일 앱 트래픽 수치를 개별 포트에 잘못 배분하지 않는다.
- 설계: 기존 ConnectionMap/LocalServersModel/AppTraffic 각각의 snapshot time·coverage·generation을 가진 값 데이터를 병합, PID 재사용 및 과거 시점 값의 잘못된 join 예방. 기존 조회 수단 유지; 보이는 동안만 제한된 공유 갱신, hidden view에서 호출 0 (이미 사용자 승인한 별도 알림은 유지). 인터페이스/경로는 운영체제에서 연결별 증거가 있을 때만 특정하고 NWPath 일반 상태를 개별 소켓에 대입하지 않음. DNS 자동 역조회/외부 포트 검사·패킷 캡처 없음. 기존 Stop은 현재 대상 재검증과 명시적 확인 유지; 여기서 자동 kill/방화벽 변경 없음.
- 수용: loopback·wildcard·IPv6·특정 인터페이스의 합성 소켓, listener만 있음, 연결 상태 혼합, 권한 부족, stale snapshot, PID/port 재사용, partial nettop stdout; unknown은 unknown. 바이트 카운터 합산 범위 표시, view close에서 추가 폴링 없음, 명시적 복사 외 주소 기록/전송 없음. 사용자 기기의 실제 네트워크를 스캔하지 않고 fixture로 검증.
- 근거 C 기존 세 소스. B [Apple NWPath](https://developer.apple.com/documentation/network/nwpath), [usesInterfaceType](https://developer.apple.com/documentation/network/nwpath/usesinterfacetype%28_%3A%29): 경로가 특정 인터페이스 유형을 사용할 수 있는지를 나타내며 다른 프로세스의 실제 통신 인터페이스나 공개 인터넷 노출을 입증하지 않는다. 직접 대응하는 제품 REA 행은 확인되지 않음.

## 3. 구현 공통 기준과 제외

- 신규 유틸리티 번호가 아니라 기존 기능군의 task-level action으로 노출. 공통 `AOMVerb`/search catalog/실행 결과 및 실패 경로를 연결한다. 사용자의 현재 화면과 입력 선택만 묻고 필요 없는 토글/카드/홍보 텍스트 추가 금지.
- 성능: 기본 꺼짐뿐 아니라 사용하지 않는 동안 watcher·타이머·네트워크·AX 탐색·OCR가 0이어야 한다. 무겁다면 작업 요청 순간 백그라운드 bounded streaming+cancel, 기존 jobs에 연결. 모든 I/O/비교는 MainActor 밖, UI는 값 타입 결과만 구독.
- 안전: 대상/입력/선택 버전을 승인 당시 pin, 변경·권한 회수 후 오래된 완료 무효화. 안전한 새 사본이 기본이며 실제 원본 대체/이동은 기존 리뷰·승인과 no-replace/rollback 정책 유지. 파일 Promise/검토 데이터는 생성한 경로만 제한 정리. 민감 데이터의 의도하지 않은 기록·네트워크·클립보드 변경 없음.
- 기능별 합성 fixtures→기존 회귀→macOS CI→실기(지원 여부/파일 약속/DiskArbitration 등) 순. 실제 사용자의 파일/설정/계정은 테스트하지 않는다. 지금은 정적 코드 및 기존 Ghidra 산출물 검토이며 새 기능 코드·빌드·런타임 검증·릴리스는 완료하지 않았다.

**출시 제안**: U1~U3를 먼저 각각 작은 변경으로 검증, U4의 제한된 이미지 사본·검사만 다음 버전에, U5와 U6는 별도 실기 지원성 확인 후. U7은 기존 진단 서랍에 한정한 opt-in 보강, U8은 기존 네트워크 화면을 정리하는 통합 작업으로 따로 검증한다. 최근 9.20의 안정성 작업을 깨며 여러 기능을 한꺼번에 넣지 않는다.
