import Foundation

/// 9.16: the Tools page, the menu editor and the steps of a paste recipe show
/// English names, and "다크 모드" or "와이파이" found nothing there.
public enum KoreanWords {
    /// Each word of the query is in these words, however they are spaced.
    public static func have(_ words: String, _ query: String) -> Bool {
        let asked = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, asked.contains(where: { $0.unicodeScalars.contains { (0x3131...0xD7A3).contains($0.value) } }) else { return false }
        let said = words.lowercased().filter { !$0.isWhitespace }
        return asked.allSatisfy { said.contains($0.lowercased()) }
    }
}

public extension SystemToolGroup {
    var korean: String {
        switch self {
        case .toggles: "빠른 전환, 켜고 끄기"
        case .display: "화면, 디스플레이, 모니터"
        case .power: "배터리, 전원, 절전"
        case .apps: "앱, 응용 프로그램"
        case .storage: "저장 공간, 용량, 디스크"
        case .network: "네트워크, 인터넷"
        case .homebrew: "홈브루"
        case .fixIt: "문제 해결, 고치기, 수리"
        case .tweaks: "세부 설정, 미세 조정"
        }
    }
}

public extension SystemToolInfo {
    /// What it is called in Korean, and what people ask for.
    var korean: String {
        switch id {
        case .darkMode: "다크 모드, 어두운 화면, 라이트 모드"
        case .keepAwake: "잠자기 방지, 깨어 있기, 화면 안 꺼지게"
        case .hideMenuBar: "메뉴 막대 숨기기, 메뉴바 가리기"
        case .dockAutoHide: "독 자동 숨기기, 독 가리기"
        case .hidden: "숨김 파일 보기, 숨은 파일"
        case .desktop: "바탕화면 아이콘 숨기기, 데스크탑 아이콘"
        case .wifi: "와이파이, 무선 인터넷"
        case .bluetooth: "블루투스 기기 연결, 에어팟, 헤드폰, 이어폰"
        case .lowPower: "저전력 모드, 배터리 절약"
        case .bluetoothBatteries: "블루투스 배터리 잔량, 에어팟, 키보드, 마우스"
        case .resolution: "해상도, 화면 크기"
        case .brightness: "밝기, 화면 밝게, 어둡게"
        case .windowDim: "창 뒤 어둡게, 딤, 집중"
        case .lockScreen: "화면 잠금, 잠그기"
        case .sleep: "잠자기, 재우기"
        case .sleepDisplays: "화면 끄기, 디스플레이 잠자기, 모니터 끄기"
        case .sleepTimer: "잠자기 타이머, 취침 예약"
        case .awakeWhileApp: "앱 실행 중 잠자기 방지, 깨어 있기"
        case .batteryDetails: "배터리 정보, 배터리 상태, 성능 최대치, 충전 횟수, 사이클"
        case .activity: "활성 상태, 작업 관리자, 프로세스, 씨피유, 메모리 사용량"
        case .killApps: "앱 강제 종료, 앱 끄기, 앱 종료"
        case .relaunchApp: "앱 다시 실행, 앱 재시작"
        case .uninstall: "앱 삭제, 앱 제거, 프로그램 지우기"
        case .appUpdates: "앱 업데이트, 최신 버전"
        case .loginItems: "로그인 항목, 시작 프로그램, 자동 실행"
        case .awakeReasons: "잠자기 안 되는 이유, 깨어 있는 이유"
        case .resetSavedState: "창 상태 초기화, 창 복원 재설정"
        case .freeUpSpace: "용량 확보, 저장 공간 정리, 디스크 청소, 캐시 삭제"
        case .eject: "디스크 꺼내기, 추출, 유에스비 꺼내기"
        case .backups: "백업, 폴더 복사, 미러"
        case .installDMG: "디스크 이미지 설치, 앱 설치"
        case .networkInfo: "네트워크 정보, 아이피 주소"
        case .speedTest: "인터넷 속도 측정, 속도 테스트"
        case .vpn: "브이피엔, 가상 사설망"
        case .hotspotSaver: "핫스팟 데이터 절약, 테더링"
        case .connections: "네트워크 연결, 방화벽, 접속 중인 앱"
        case .localServers: "로컬 서버, 포트, 개발 서버"
        case .dns: "디엔에스 캐시 비우기, 초기화"
        case .homebrew: "홈브루, 패키지"
        case .finder: "파인더 재시작, 다시 시작"
        case .restartDock: "독 재시작, 다시 시작"
        case .restartMenuBar: "메뉴 막대 재시작, 메뉴바 다시 시작"
        case .repair: "복구, 수리, 재색인"
        case .launchServices: "다음으로 열기 목록 복구, 기본 앱"
        case .spotlight: "스포트라이트 재색인, 검색 색인"
        case .finderDisplay: "파인더 보기 설정, 확장자, 경로 막대, 상태 막대"
        case .dockSettings: "독 설정"
        case .screenshotDefaults: "스크린샷 기본 설정, 화면 캡처, 캡쳐"
        case .extensions: "파일 확장자 보기"
        case .pathbar: "경로 막대 보기"
        case .statusbar: "상태 막대 보기"
        case .posixtitle: "제목에 전체 경로"
        case .showLibrary: "라이브러리 폴더 보기"
        case .dockactive: "독에 실행 중인 앱만"
        case .dockdelay: "독 바로 나타나기, 지연 없애기"
        case .dockrecents: "독 최근 사용한 앱"
        case .menuBarSpacing: "메뉴 막대 간격, 메뉴바 아이콘 간격, 노치"
        case .shotshadow: "스크린샷 그림자"
        case .shotformat: "스크린샷 형식, 파일 형식"
        case .shotfolder: "스크린샷 저장 위치, 저장 폴더"
        }
    }
}

public extension PasteRecipeOperation {
    var korean: String {
        switch self {
        case .builtIn: "기본 레시피"
        case .trimWhitespace: "앞뒤 공백 없애기, 띄어쓰기"
        case .removeBlankLines: "빈 줄 없애기"
        case .collapseSpaces: "연속 공백 하나로, 띄어쓰기 정리"
        case .joinLines: "줄 합치기, 한 줄로, 줄바꿈 없애기"
        case .normalizeLineEndings: "줄바꿈 문자 통일"
        case .normalizeQuotes: "따옴표 곧게"
        case .normalizeBullets: "글머리 기호를 마크다운 목록으로"
        case .removeHiddenCharacters: "보이지 않는 문자 없애기, 숨은 글자"
        case .removeFootnotes: "각주 번호 없애기"
        case .removeMailto: "메일 주소만 남기기"
        case .removeTracking: "링크 추적 없애기, 주소 정리"
        case .cleanHTML: "에이치티엠엘 태그 없애기"
        case .markdownLink: "마크다운 링크"
        case .lowercase: "소문자로"
        case .uppercase: "대문자로"
        case .titleCase: "단어 첫 글자 대문자로"
        case .sortLines: "줄 정렬, 가나다순"
        case .uniqueLines: "중복 줄 없애기"
        case .prettyJSON: "제이슨 보기 좋게, 들여쓰기"
        case .minifyJSON: "제이슨 한 줄로, 압축"
        case .slug: "주소용 이름, 슬러그"
        case .findReplace: "찾아 바꾸기, 치환"
        }
    }
}
