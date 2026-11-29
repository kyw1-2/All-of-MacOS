# AOM 7.25.1 기능 추가 및 정리

기준 커밋은 `a98f5b6`이다. 기능 범위는 Oracle의 `/data/work/rea/apps725/AOM7251-적용명세서-앱9종-5개기능-20261128.md` §3.1–3.5를 따른다.

| 기능 | 앱에서 실행하는 경로 | 동작 |
| --- | --- | --- |
| AOM 받아쓰기 | Settings → General → Dictation 또는 Start/Stop AOM Dictation 액션 | ⌃⌥D를 누르고 말한 뒤 놓으면 현재 편집기에 삽입한다. Automation에서는 기존 키 누름과 키 뗌 트리거에 각 액션을 연결한다. fn 두 번은 macOS 받아쓰기 꺼짐을 확인할 수 있을 때 선택한다. 한국어와 영어는 입력소스를 따르거나 고정할 수 있다. 부분 전사, Esc 취소, 용어집, Apple Intelligence 정리와 앱별 문체, 7일 이력을 지원한다. |
| 입력소스·스크롤 | Settings → General의 입력소스 규칙·커서 배지, Settings → Automation → Scroll direction | 기존 앱별 규칙과 커서 배지를 사용한다. 활성 앱의 마지막 TIS 상태를 기억하고 전환 후 한 번 보정한다. 마우스 휠과 트랙패드 계열 스크롤을 각각 반전하며 앱별 예외를 지정할 수 있다. |
| 미디어 압축·업로드 | Finder 서비스, Files Shelf 메뉴, Compress Media or PDF 액션, Files → Remote & Sync의 Share 메뉴 및 드롭 영역, Capture → After capture | HEIC·JPEG·WebP 이미지, 텍스트가 선택 가능한 PDF, 최대 60초 동영상에 대해 원본보다 작은 별도 파일을 만든다. 클립보드 자동 압축과 캡처 자동 업로드는 별도 설정이다. S3는 공개 URL 또는 1·3·7일 서명 URL, WebDAV·SFTP는 연결 루트에 대응하는 공개 HTTPS 주소를 사용한다. 링크는 업로드 성공 후 복사한다. |
| 센서·팬 | System Tools → Power의 Battery & Hardware 및 Sensors, Settings → General → Hardware sensors | 최근 60초의 온도·전력·팬 그래프, CPU 온도·팬·어댑터 중 선택하는 메뉴바 표시, 임계값 알림, 5점 팬 커브를 제공한다. 어댑터 입력과 협상 정격, 부호가 있는 배터리 전력을 표시한다. |
| 링크 라우팅 | Settings → Links 또는 런처의 Link Rules | 기존 규칙을 읽고 브라우저 프로필과 앱 번들 ID·URL 템플릿을 추가할 수 있다. Chrome 계열과 Firefox 프로필을 발견한다. 등록한 단축 도메인만 HEAD 요청을 보내며, 추적 파라미터를 정리한 주소를 규칙에 대입한다. Test는 앱을 실행하지 않고 규칙 결과를 표시한다. |

## 런타임 및 검증 조건

- 받아쓰기는 SpeechAnalyzer 또는 온디바이스 지원이 있는 Speech Recognizer를 쓴다. 최초 모델 설치에는 네트워크가 필요할 수 있다. AX로 편집할 수 없는 앱에서는 붙여넣고 기존 클립보드를 복원한다.
- 스크롤 장치 분류는 이벤트의 연속성과 스크롤 단계 정보로 판단한다. 물리 장치별 식별은 필요할 때 별도 검증한다.
- 센서 화면은 열려 있을 때 약 8초마다 읽는다. 메뉴바만 켜면 약 30초마다 읽고, 임계값 감시를 켜면 더 자주 읽는다. 팬 커브는 지원하는 팬과 최신 서명 헬퍼가 필요하다. 제어 실패, 과열, 헬퍼 연결 종료 시 Auto로 복귀한다.
- S3 링크 서명은 AWS의 공개 테스트 벡터로 확인한다. 실제 목적지의 ACL과 만료 여부는 해당 연결에서 검증한다. [AWS Signature Version 4](https://docs.aws.amazon.com/AmazonS3/latest/developerguide/sigv4-query-string-auth.html)
- 프리뷰와 벤치마크는 Debug 또는 `AOM_INTERNAL_PREVIEWS` 빌드에서 켠다. 미디어 키 테스트는 키 누름·뗌 이벤트를 직접 비교한다. 이벤트를 보내지 않는 테스트 실행은 성공을 반환하지 않는다.

## 리뷰 후 수정 (Claude, 2026-11-29) — 7.26.0으로 배포

7.25.1은 이미 배포된 태그라 이 작업은 **7.26.0 (2026112901)** 으로 올린다.

- 클립보드 자동 압축은 파일용 형식 설정(HEIC 기본)을 그대로 써서 클립보드를 HEIC 하나로 바꿨다. HEIC·WebP 클립보드는 많은 앱이 붙여넣지 못한다. 이제 클립보드는 JPEG, 실제 투명 픽셀이 있으면 PNG로만 쓴다. macOS 스크린샷은 불투명해도 알파 채널이 있어 채널 정보 대신 픽셀로 판단한다(실측: `screencapture` PNG는 `hasAlpha: yes`).
- 클립보드 항목에 이미지 외 형식(Keynote 도형의 자체 데이터, 웹 이미지의 HTML 등)이 함께 있으면 압축하지 않는다. 기존 조건은 이런 항목도 이미지 하나로 덮어써 원래 앱 데이터를 잃게 했다. 실측: 화면 캡처를 클립보드로 보내면 `public.png` 한 가지뿐이다.
- `Compressed Originals` 폴더가 끝없이 커지지 않도록 7일 지난 원본을 지운다.
- 실측: 5.7 MB 전체 화면 스크린샷 → 0.55 MB JPEG (91 % 감소, 0.50초). 명세 기준은 3초 내 60 %.
