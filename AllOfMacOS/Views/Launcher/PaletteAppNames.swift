import Foundation

/// 9.16: what an app is called besides its file's name. On a Mac in English
/// "계산기" and "크롬" found no app at all: only "Calculator" was compared.
enum PaletteAppNames {
    /// The app's own Korean name, then what people call it. No disk.
    static func others(_ name: String, own: String? = nil) -> [String] {
        var names = [own].compactMap { $0 } + (common[key(name)] ?? [])
        names.removeAll { $0 == name || !isKorean($0) }
        // "시스템설정" too.
        names += names.filter { $0.contains(" ") }.map { $0.replacingOccurrences(of: " ", with: "") }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    static func isKorean(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3131...0x318E).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) }
    }

    /// The name in the app's Korean Info.plist strings. Apple's apps keep all
    /// languages in one table, others a file for each. Reads the disk: only
    /// where the list of apps is made.
    static func own(_ url: URL) -> String? {
        autoreleasepool {
            let resources = url.appendingPathComponent("Contents/Resources", isDirectory: true)
            var words: [String: Any]?
            if let data = try? Data(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")),
               let table = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                words = table["ko"] as? [String: Any]
            }
            if words == nil {
                let file = resources.appendingPathComponent("ko.lproj/InfoPlist.strings")
                words = (try? NSDictionary(contentsOf: file, error: ())) as? [String: Any]
            }
            let name = words?["CFBundleDisplayName"] as? String ?? words?["CFBundleName"] as? String
            return name?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// "Adobe Photoshop 2026" is "adobe photoshop".
    private static func key(_ name: String) -> String {
        var words = name.lowercased().split(separator: " ")
        if words.count > 1, let last = words.last, last.count == 4, last.hasPrefix("20"), Int(last) != nil { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// As they are spoken of: most keep their English name in Korean, a few of
    /// Apple's have a second one.
    private static let common: [String: [String]] = [
        "system settings": ["환경설정"], "calendar": ["달력"], "passwords": ["비밀번호"], "notes": ["노트"], "messages": ["문자"],
        "activity monitor": ["작업 관리자"], "stickies": ["스티커 메모"],
        "safari": ["사파리"], "mail": ["메일"], "app store": ["앱스토어"], "facetime": ["페이스타임"], "freeform": ["프리폼"],
        "automator": ["오토메이터"], "photo booth": ["포토 부스"], "time machine": ["타임머신"], "quicktime player": ["퀵타임 플레이어"],
        "mission control": ["미션 컨트롤"], "siri": ["시리"], "xcode": ["엑스코드"], "keynote": ["키노트"], "pages": ["페이지스"],
        "numbers": ["넘버스"], "logic pro": ["로직 프로"], "final cut pro": ["파이널 컷 프로"], "garageband": ["개러지밴드"], "imovie": ["아이무비"],
        "google chrome": ["구글 크롬", "크롬"], "google drive": ["구글 드라이브"], "google docs": ["구글 문서", "구글 독스"],
        "google sheets": ["구글 시트"], "google slides": ["구글 슬라이드"], "firefox": ["파이어폭스"], "microsoft edge": ["엣지"],
        "arc": ["아크"], "brave browser": ["브레이브"], "whale": ["웨일"], "naver whale": ["네이버 웨일", "웨일"],
        "microsoft excel": ["엑셀"], "microsoft word": ["워드"], "microsoft powerpoint": ["파워포인트", "피피티"], "microsoft outlook": ["아웃룩"],
        "microsoft onenote": ["원노트"], "microsoft teams": ["팀즈"], "onedrive": ["원드라이브"], "hancom office hwp": ["한글", "한컴 한글", "아래아 한글"],
        "kakaotalk": ["카카오톡", "카톡"], "line": ["라인"], "telegram": ["텔레그램"], "whatsapp": ["왓츠앱"], "slack": ["슬랙"],
        "discord": ["디스코드"], "zoom.us": ["줌"], "zoom": ["줌"], "notion": ["노션"], "notion calendar": ["노션 캘린더"], "obsidian": ["옵시디언"],
        "figma": ["피그마"], "visual studio code": ["비주얼 스튜디오 코드", "브이에스코드"], "cursor": ["커서"], "docker": ["도커"],
        "iterm": ["아이텀"], "spotify": ["스포티파이"], "steam": ["스팀"], "chatgpt": ["챗지피티"], "claude": ["클로드"], "deepseek": ["딥시크"],
        "adobe photoshop": ["포토샵"], "adobe illustrator": ["일러스트레이터", "일러스트"], "adobe premiere pro": ["프리미어 프로"],
        "adobe after effects": ["애프터 이펙트"], "adobe lightroom": ["라이트룸"], "adobe acrobat reader": ["아크로뱃 리더"],
        "tailscale": ["테일스케일"], "bandizip": ["반디집"], "dropbox": ["드롭박스"], "evernote": ["에버노트"],
    ]
}
