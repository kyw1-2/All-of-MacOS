import AOMCore
import AppKit
import ApplicationServices
import NaturalLanguage

enum ClipboardItemClass: String, Codable, CaseIterable {
    case unclassified, link, email, phone, date, address, money, trackingNumber
    case personName, organizationName, code, path, secret, other
}

enum ClipboardDestinationKind: String, Codable, CaseIterable, Sendable {
    case search, password, chat, code, terminal, cell, canvas, text, unknown
}

struct ClipboardDestinationContext: Equatable {
    var bundleID: String?
    var appName: String?
    var windowTitle: String?
    var kind: ClipboardDestinationKind = .unknown
    var isSecureInput = false
    /// Placeholder / label / description of the focused field, lower-cased.
    var fieldHint = ""
    var source: Source = .none
    /// The destination is on the excluded-app list; nothing about it was read.
    var isExcluded = false
    /// A local screen check found sensitive text, not necessarily a password field.
    var isSensitiveWindow = false
    enum Source: String { case none, accessibility, appCategory, model }

    /// Password fields, secure keyboard input and excluded apps get no
    /// suggestions, no model look at the window and no paste-log entries
    /// (audit 2026-10-29, PA-01 and PA-02).
    var blocksSuggestions: Bool { isSecureInput || kind == .password || isExcluded || isSensitiveWindow }
}

/// The one privacy decision shared by capture, suggestions, the paste log and
/// MCP, taken before any Accessibility or screen read of the destination
/// (audit 2026-10-29, PA-01 and PA-02).
enum ClipboardPrivacyGate {
    enum Verdict: Equatable { case allowed, excludedApp, secureInput }

    static func suggestions(destinationBundleID: String?, settings: ClipboardStore.Settings,
                            secureInput: Bool) -> Verdict {
        if settings.excludes(destinationBundleID) { return .excludedApp }
        // Secure keyboard entry means a password field (or a terminal in
        // secure mode) has the keyboard: suggest nothing, read nothing.
        if secureInput { return .secureInput }
        return .allowed
    }

    /// The context recorded when the gate stops a request: no window title,
    /// field label or app category was read.
    static func blockedContext(_ verdict: Verdict, bundleID: String?) -> ClipboardDestinationContext {
        var context = ClipboardDestinationContext(bundleID: bundleID)
        context.isExcluded = verdict == .excludedApp
        if verdict == .secureInput {
            context.kind = .password
            context.isSecureInput = true
        }
        return context
    }
}

/// The destination of a suggestion request, decoupled from
/// `NSRunningApplication` so tests can describe one directly.
struct ClipboardSuggestionTarget: Equatable {
    var pid: pid_t?
    var bundleID: String?
    var appName: String?

    init(pid: pid_t?, bundleID: String?, appName: String?) {
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
    }

    init?(_ app: NSRunningApplication?) {
        guard let app else { return nil }
        self.init(pid: app.processIdentifier, bundleID: app.bundleIdentifier, appName: app.localizedName)
    }
}

// MARK: - Item classification

enum ClipboardItemClassifier {
    private static let tracking = try! NSRegularExpression(pattern: #"^(?:1Z[A-Z0-9]{16}|\d{20,22}|\d{15}|\d{12}|\d{10}|[A-Z]{2}\d{9}[A-Z]{2})$"#)
    private static let money = try! NSRegularExpression(pattern: #"^(?:\p{Sc}\s?\d[\d,.\s]*|\d[\d,.\s]*\s?(?:\p{Sc}|[A-Z]{3}|원|円|元))$"#)
    private static let path = try! NSRegularExpression(pattern: #"^(?:~|/)[^\s]*(?:/[^\s]+)+$|^[A-Za-z]:\\\S+$"#)
    private static var password: NSRegularExpression { ClipboardSecretScanner.passwordShape }

    /// Fails closed: whatever the outbound scanner finds in any
    /// representation, at any length and in any kind (a token in a link, a
    /// key in an image's text or past the 64 KB mark) is a secret for every
    /// consumer — suggestions, the paste log and MCP (audit PA-03).
    static func classify(_ entry: ClipboardEntry) -> ClipboardItemClass {
        if ClipboardSecretScanner.containsSecret(entry) { return .secret }
        switch entry.kind {
        case .link: return .link
        case .file: return .path
        case .image, .color: return .other
        case .text: break
        }
        return classify(text: entry.text ?? "")
    }

    /// The semantic class of a text, for ranking. Not a sharing decision:
    /// huge texts skip most patterns here, so anything that leaves the shelf
    /// is checked with `ClipboardSecretScanner` (via `classify(_:)`).
    static func classify(text raw: String) -> ClipboardItemClass {
        // Huge clips (logs, documents) are never a single field value; only
        // look for an embedded private key instead of running every pattern.
        if raw.utf8.count > 64_000 {
            return raw.contains("PRIVATE KEY-----") ? .secret : .unclassified
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unclassified }
        let whole = NSRange(text.startIndex..., in: text)
        // The outbound scanner's own patterns, so the two can never disagree
        // about a short clip.
        if ClipboardSecretScanner.matchesPattern(text) || (!text.contains(" ") && password.firstMatch(in: text, range: whole) != nil) {
            return .secret
        }
        let singleLine = !text.contains("\n")
        if singleLine && text.count <= 2_048, let detected = detectorClass(text) { return detected }
        if singleLine, tracking.firstMatch(in: text, range: whole) != nil { return .trackingNumber }
        if singleLine, money.firstMatch(in: text, range: whole) != nil { return .money }
        if singleLine, path.firstMatch(in: text, range: whole) != nil { return .path }
        if looksLikeCode(text) { return .code }
        if singleLine, text.count <= 60, let name = nameClass(text) { return name }
        return text.count < 3 ? .other : .unclassified
    }

    /// NSDataDetector types, only when the match covers the whole text.
    /// Building an NSDataDetector costs milliseconds; matching is thread-safe.
    private static let detector: NSDataDetector? = {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .date, .address]
        return try? NSDataDetector(types: types.rawValue)
    }()

    private static func detectorClass(_ text: String) -> ClipboardItemClass? {
        guard let detector else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector.firstMatch(in: text, range: range),
              match.range.length >= range.length - 1 else { return nil }
        switch match.resultType {
        case .link:
            return match.url?.scheme == "mailto" || (text.contains("@") && !text.contains("/")) ? .email : .link
        case .phoneNumber: return .phone
        case .date: return .date
        case .address: return .address
        default: return nil
        }
    }

    private static let codeSignals: [[UInt8]] = [
        ";", "{", "}", "()", "=>", "->", "==", "!=", "&&", "||", "func ", "let ", "var ", "const ",
        "def ", "import ", "return ", "class ", "#include", "</", "/>", "$ ", "sudo ", "git ", "npm ",
        "swift ", "brew ", "cd ", "ls ", "--"
    ].map { Array($0.utf8) }

    /// 9.1: read by its bytes, and no further than the second signal; thirty
    /// searches of the whole string were an eighth of the launch sweep.
    static func looksLikeCode(_ raw: String) -> Bool {
        var text = raw
        let (hits, lines, indented) = text.withUTF8 { bytes -> (Int, Int, Int) in
            guard let start = bytes.baseAddress else { return (0, 0, 0) }
            var hits = 0
            for signal in codeSignals where memmem(start, bytes.count, signal, signal.count) != nil {
                hits += 1
                if hits == 2 { return (2, 0, 0) }
            }
            var lines = 0, indented = 0, lineStart = 0
            for end in 0...bytes.count where end == bytes.count || bytes[end] == 0x0A || bytes[end] == 0x0D {
                if end > lineStart {
                    lines += 1
                    if bytes[lineStart] == 0x09 || (end - lineStart >= 4 && (0..<4).allSatisfy { bytes[lineStart + $0] == 0x20 }) {
                        indented += 1
                    }
                }
                lineStart = end + 1
            }
            return (hits, lines, indented)
        }
        return hits >= 2 || (lines > 2 && indented * 3 >= lines) ||
            (lines == 1 && hits >= 1 && text.count < 200 && text.first.map { !$0.isUppercase } == true)
    }

    /// 7.27: one tagger, reused under a lock (NLTagger is not thread-safe);
    /// a new one per classification loaded the model each time.
    private static let nameTagger = AOMLocked(NLTagger(tagSchemes: [.nameType]))

    private static func nameClass(_ text: String) -> ClipboardItemClass? {
        nameTagger.withValue { tagger in nameClass(text, tagger: tagger) }
    }

    private static func nameClass(_ text: String, tagger: NLTagger) -> ClipboardItemClass? {
        tagger.string = text
        defer { tagger.string = "" }
        var person = 0, org = 0, words = 0
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, _ in
            words += 1
            if tag == .personalName { person += 1 } else if tag == .organizationName { org += 1 }
            return true
        }
        guard words > 0, words <= 6 else { return nil }
        if person > 0 && person >= org { return .personName }
        if org > 0 { return .organizationName }
        return nil
    }
}

// MARK: - Destination context

enum ClipboardDestinationReader {
    private static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
                                                 "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "io.alacritty",
                                                 "co.zeit.hyper", "com.github.wez.wezterm"]
    private static let editors: Set<String> = ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
                                               "com.sublimetext.4", "com.jetbrains.intellij", "com.jetbrains.pycharm",
                                               "com.panic.Nova", "dev.zed.Zed", "com.exafunction.windsurf", "com.barebones.bbedit"]
    private static let chats: Set<String> = ["com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.apple.MobileSMS",
                                             "com.kakao.KakaoTalkMac", "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp",
                                             "com.microsoft.teams2", "jp.naver.line.mac", "com.facebook.archon"]
    private static let sheets: Set<String> = ["com.apple.iWork.Numbers", "com.microsoft.Excel"]
    private static let canvases: Set<String> = ["com.figma.Desktop", "com.bohemiancoding.sketch3", "com.apple.Keynote",
                                                "com.apple.freeform", "com.adobe.Photoshop", "com.pixelmatorteam.pixelmator.x"]

    /// The focused element of `app`, classified from its AX role/subrole and
    /// labels, falling back to the app's category. Accessibility calls are
    /// IPC with a timeout, so this runs off the main thread.
    static func read(pid: pid_t?, bundleID: String?, appName: String?, isolated: Bool) -> ClipboardDestinationContext {
        var context = ClipboardDestinationContext(bundleID: bundleID, appName: appName)
        guard let pid, !isolated else { return context }
        let element = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(element, 0.15)
        if let window: AXUIElement = attribute(element, kAXFocusedWindowAttribute) {
            context.windowTitle = attribute(window, kAXTitleAttribute)
        }
        if AXIsProcessTrusted(), let focused: AXUIElement = attribute(element, kAXFocusedUIElementAttribute) {
            let role: String = attribute(focused, kAXRoleAttribute) ?? ""
            let subrole: String = attribute(focused, kAXSubroleAttribute) ?? ""
            let hints = [kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute, "AXLabel"]
                .compactMap { attribute(focused, $0) as String? }
            context.fieldHint = hints.joined(separator: " ").lowercased()
            context.isSecureInput = subrole == (kAXSecureTextFieldSubrole as String)
            context.kind = kind(role: role, subrole: subrole, hint: context.fieldHint, bundleID: context.bundleID)
            if context.kind != .unknown { context.source = .accessibility }
        }
        if context.kind == .unknown || context.kind == .text, let category = category(context.bundleID) {
            context.kind = category
            context.source = .appCategory
        }
        return context
    }

    static func kind(role: String, subrole: String, hint: String, bundleID: String?) -> ClipboardDestinationKind {
        if subrole == (kAXSecureTextFieldSubrole as String) { return .password }
        if subrole == (kAXSearchFieldSubrole as String) || hint.contains("search") || hint.contains("검색") { return .search }
        if hint.contains("password") || hint.contains("비밀번호") { return .password }
        if let bundleID, terminals.contains(bundleID) { return .terminal }
        if let bundleID, editors.contains(bundleID), role == (kAXTextAreaRole as String) { return .code }
        if role == "AXCell" || (bundleID.map(sheets.contains) ?? false) { return .cell }
        if role == (kAXTextFieldRole as String) || role == (kAXTextAreaRole as String) || role == (kAXComboBoxRole as String)
            || role == "AXWebArea" { return .text }
        return .unknown
    }

    static func category(_ bundleID: String?) -> ClipboardDestinationKind? {
        guard let bundleID else { return nil }
        if terminals.contains(bundleID) { return .terminal }
        if editors.contains(bundleID) { return .code }
        if chats.contains(bundleID) { return .chat }
        if sheets.contains(bundleID) { return .cell }
        if canvases.contains(bundleID) { return .canvas }
        return nil
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        return value as? T
    }
}
