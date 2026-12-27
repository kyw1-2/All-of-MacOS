import AOMCore
import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import CoreMIDI
import CoreWLAN
import IOBluetooth
import Network

// 3.1.0 parity actions: the remaining BetterTouchTool, Paste and CleanShot X
// features that run locally (no cloud, Magic Mouse or Stream Deck). Pure logic
// sits in small enums so it is unit tested; the system calls stay in
// `ParityActions`, which `ActionExecutor` reaches only without a test hook.

// MARK: - Text transforms

/// Rewrites shared by Transform Selected Text and Transform Clipboard Text.
enum TextTransform: String, CaseIterable, Identifiable {
    case uppercase, lowercase, titleCase, sentenceCase
    case trimWhitespace, collapseSpaces, removeLineBreaks
    case camelCase, snakeCase, kebabCase
    case urlEncode, urlDecode
    case sortLines, reverseLines, removeDuplicateLines
    case plainText
    /// 7.22: dkssud ↔ 안녕 (the 2-set Korean layout).
    case koreanEnglishLayout

    var title: String {
        switch self {
        case .uppercase: return "UPPER CASE"
        case .lowercase: return "lower case"
        case .titleCase: return "Title Case"
        case .sentenceCase: return "Sentence case"
        case .trimWhitespace: return "Trim Whitespace"
        case .collapseSpaces: return "Collapse Repeated Spaces"
        case .removeLineBreaks: return "Join Lines"
        case .camelCase: return "camelCase"
        case .snakeCase: return "snake_case"
        case .kebabCase: return "kebab-case"
        case .urlEncode: return "URL Encode"
        case .urlDecode: return "URL Decode"
        case .sortLines: return "Sort Lines"
        case .reverseLines: return "Reverse Lines"
        case .removeDuplicateLines: return "Remove Duplicate Lines"
        case .plainText: return "Plain Text (remove formatting)"
        case .koreanEnglishLayout: return "Fix Korean/English Typing (dkssud ↔ 안녕)"
        }
    }

    /// RFC 3986 unreserved characters; everything else is percent-encoded.
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    func apply(_ text: String, locale: Locale = .current) -> String {
        switch self {
        case .uppercase: return text.uppercased(with: locale)
        case .lowercase: return text.lowercased(with: locale)
        case .titleCase: return text.capitalized(with: locale)
        case .sentenceCase: return Self.sentenceCased(text, locale: locale)
        case .trimWhitespace: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .collapseSpaces: return Self.collapsingSpaces(text)
        case .removeLineBreaks: return Self.joiningLines(text)
        case .camelCase:
            let words = Self.words(text)
            guard let first = words.first else { return text }
            return first.lowercased(with: locale)
                + words.dropFirst().map { $0.lowercased(with: locale).capitalized(with: locale) }.joined()
        case .snakeCase, .kebabCase:
            let words = Self.words(text)
            guard !words.isEmpty else { return text }
            return words.map { $0.lowercased(with: locale) }.joined(separator: self == .snakeCase ? "_" : "-")
        case .urlEncode: return text.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? text
        case .urlDecode: return text.removingPercentEncoding ?? text
        case .sortLines:
            return Self.mapLines(text) { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        case .reverseLines: return Self.mapLines(text) { $0.reversed() }
        case .removeDuplicateLines:
            return Self.mapLines(text) { lines in
                var seen = Set<String>()
                return lines.filter { seen.insert($0).inserted }
            }
        case .plainText: return text
        case .koreanEnglishLayout: return HangulLayoutConverter.convert(text)
        }
    }

    /// Words for the naming styles: split on anything that is not a letter or
    /// digit, and on a lower-to-upper case change ("fileName" → file, Name).
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for character in text {
            if character.isLetter || character.isNumber {
                if let previous, !current.isEmpty, previous.isLowercase || previous.isNumber, character.isUppercase {
                    words.append(current); current = ""
                }
                current.append(character)
            } else if !current.isEmpty {
                words.append(current); current = ""
            }
            previous = character
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    static func sentenceCased(_ text: String, locale: Locale) -> String {
        var result = ""
        var capitalizeNext = true
        for character in text.lowercased(with: locale) {
            if capitalizeNext, character.isLetter {
                result += String(character).uppercased(with: locale)
                capitalizeNext = false
                continue
            }
            result.append(character)
            if ".!?".contains(character) || character.isNewline { capitalizeNext = true }
            else if character.isNumber { capitalizeNext = false }
        }
        return result
    }

    static func collapsingSpaces(_ text: String) -> String {
        var result = ""
        var lastWasSpace = false
        for character in text {
            let isSpace = character == " " || character == "\t"
            if isSpace && lastWasSpace { continue }
            result.append(isSpace ? " " : character)
            lastWasSpace = isSpace
        }
        return result
    }

    static func joiningLines(_ text: String) -> String {
        lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Applies a line operation while keeping one trailing line break in place,
    /// so sorting "b\na\n" gives "a\nb\n" rather than a leading empty line.
    static func mapLines(_ text: String, _ transform: ([String]) -> [String]) -> String {
        var all = lines(text)
        let trailingBreak = all.count > 1 && all.last == ""
        if trailingBreak { all.removeLast() }
        return transform(all).joined(separator: "\n") + (trailingBreak ? "\n" : "")
    }
}

// MARK: - Selected text

enum TextActionSupport {
    static let defaultSearchURL = "https://www.google.com/search?q={query}"
    static let searchPresets: [(name: String, url: String)] = [
        ("Google", defaultSearchURL),
        ("DuckDuckGo", "https://duckduckgo.com/?q={query}"),
        ("Naver", "https://search.naver.com/search.naver?query={query}"),
        ("Wikipedia", "https://en.wikipedia.org/w/index.php?search={query}"),
        ("Apple Developer", "https://developer.apple.com/search/?q={query}"),
        ("GitHub", "https://github.com/search?q={query}")
    ]

    /// Any URL scheme works (custom app schemes too); `{query}` is required.
    static func isValidSearchTemplate(_ template: String) -> Bool {
        guard template.contains("{query}"), !template.contains(where: \.isWhitespace) else { return false }
        return URL(string: template.replacingOccurrences(of: "{query}", with: "x"))?.scheme?.isEmpty == false
    }

    static func searchURL(template: String, query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isValidSearchTemplate(template),
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: TextTransform.unreserved) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{query}", with: encoded))
    }

    /// Workflow variables hold at most 512 characters.
    static func variableValue(_ text: String) -> String { String(text.prefix(512)) }
}

@MainActor
enum SelectedTextReader {
    /// Accessibility first, which has no clipboard side effects; ⌘C otherwise.
    static func read(_ completion: @escaping (String?) -> Void) {
        if let text = accessibilitySelection(), !text.isEmpty { completion(text); return }
        copySelection(completion)
    }

    static func accessibilitySelection() -> String? {
        guard AXIsProcessTrusted(), let focused = AOMAX.focusedElement(timeout: 0.25) else { return nil }
        return AOMAX.string(focused, kAXSelectedTextAttribute)
    }

    // On the main thread only, like everything here.
    nonisolated(unsafe) private static var isCopying = false

    /// Pure: whether what is on the clipboard now can be the answer to the ⌘C.
    nonisolated static func isAnswer(types: [NSPasteboard.PasteboardType], asked: pid_t?, front: pid_t?) -> Bool {
        front == asked && !types.contains(.init("com.apple.is-remote-clipboard"))
    }

    /// For apps that do not expose AXSelectedText (many Electron apps and web
    /// views): press ⌘C, read the string, then put the user's clipboard back.
    /// AOM's own history is paused around the probe so neither write is kept.
    static func copySelection(_ completion: @escaping (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        // One at a time: a second one would take the first one's copy for the
        // user's clipboard.
        guard !isCopying else { completion(nil); return }
        isCopying = true
        let asked = NSWorkspace.shared.frontmostApplication?.processIdentifier
        PasteboardSnapshot.capture(pasteboard) { snapshot in
            guard let snapshot, NSWorkspace.shared.frontmostApplication?.processIdentifier == asked else {
                isCopying = false
                completion(nil); return
            }
            let before = pasteboard.changeCount
            // 7.27: a counted hold, so the user's own pause is never touched.
            let release = ClipboardStore.shared.beginInternalSuppression()
            // 9.6.2: the clipboard is put back over the answer to this ⌘C and
            // nothing else. A copy that came from another device or after the
            // front app changed is the user's own: it stays, and isn't used.
            func finish(_ text: String?, answer: Int? = nil) {
                if let answer, pasteboard.changeCount == answer { snapshot.restore(to: pasteboard) }
                release()
                isCopying = false
                completion(text)
            }
            guard SyntheticInput.key(8, flags: .maskCommand) else { finish(nil); return }
            var attempts = 0
            func poll() {
                let change = pasteboard.changeCount
                if change != before {
                    guard isAnswer(types: pasteboard.types ?? [], asked: asked,
                                   front: NSWorkspace.shared.frontmostApplication?.processIdentifier) else { finish(nil); return }
                    let text = pasteboard.string(forType: .string)
                    // 9.3.1: an app empties the clipboard before it writes. A
                    // look in between found no text and put the old clipboard
                    // back, and what the app then wrote stayed there.
                    if text != nil || pasteboard.types?.isEmpty == false {
                        // Something newer came between the two looks.
                        finish(pasteboard.changeCount == change ? text : nil, answer: change)
                        return
                    }
                }
                attempts += 1
                guard attempts < 15 else { finish(nil, answer: change == before ? nil : change); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { poll() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { poll() }
        }
    }
}

// MARK: - Menus

enum MenuPath {
    static let separators: Set<Character> = [">", "›", "→", "▸"]

    /// "File > Export > PDF…" → ["File", "Export", "PDF…"].
    static func components(_ path: String) -> [String] {
        path.split(whereSeparator: { separators.contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Case- and accent-insensitive, ignoring a trailing ellipsis ("…" or "...").
    static func normalized(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("…") || text.hasSuffix(".") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Exact title, or a whole-title `*` / `?` wildcard pattern.
    static func matches(_ title: String, _ wanted: String) -> Bool {
        let pattern = normalized(wanted)
        guard !pattern.isEmpty else { return false }
        if pattern.contains("*") || pattern.contains("?") {
            return WorkflowBranchCondition.wildcardMatches(pattern, normalized(title))
        }
        return normalized(title) == pattern
    }

    /// Chooses the item within `budget` seconds; nil means success, otherwise
    /// the reason it failed. Off the main thread, unless the app is AOM.
    static func choose(_ path: String, pid: pid_t, budget: TimeInterval = 2) -> String? {
        let parts = components(path)
        guard !parts.isEmpty else { return "The menu path is empty." }
        let limit = AXDeadline(perRequest: 0.5, budget: budget), app = AOMAX.app(pid)
        func children(_ element: AXUIElement) -> [AXUIElement] { limit.allow(element) ? AX.children(element) : [] }
        guard limit.allow(app), let bar = AOMAX.element(app, kAXMenuBarAttribute) else {
            return "The app has no accessible menu bar."
        }
        var level = children(bar)
        for (index, part) in parts.enumerated() {
            guard let item = level.first(where: { limit.allow($0) && matches(AX.string($0, kAXTitleAttribute) ?? "", part) }) else {
                return limit.isSpent ? "The app took too long to answer." : "No menu item named “\(part)”."
            }
            if index == parts.count - 1 {
                if limit.allow(item), AX.bool(item, kAXEnabledAttribute) == false { return "“\(part)” is disabled right now." }
                return AXMenuSearch.press(item) ? nil : "“\(part)” could not be chosen."
            }
            // A menu bar item or submenu item holds one AXMenu with the items.
            level = children(item).flatMap(children)
        }
        return nil
    }
}

/// Small Accessibility readers shared by the parity actions.
enum AX {
    static func children(_ element: AXUIElement) -> [AXUIElement] {
        AOMAX.attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        AOMAX.string(element, attribute)
    }
    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        AOMAX.attribute(element, attribute) as? Bool
    }
    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        AOMAX.element(element, attribute)
    }
    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
    static func windows(pid: pid_t, within limit: AXDeadline) -> [AXUIElement] {
        let app = AOMAX.app(pid)
        return limit.allow(app) ? AOMAX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] : []
    }
    static func isStandardWindow(_ window: AXUIElement) -> Bool {
        string(window, kAXSubroleAttribute) == (kAXStandardWindowSubrole as String)
    }
}

// MARK: - Apps and windows

/// Most-recent-first list without duplicates, used for Activate Previous App.
struct RecentRing<ID: Equatable> {
    private(set) var items: [ID] = []
    let capacity: Int
    init(capacity: Int = 16) { self.capacity = max(1, capacity) }
    mutating func note(_ id: ID) {
        items.removeAll { $0 == id }
        items.insert(id, at: 0)
        if items.count > capacity { items.removeLast(items.count - capacity) }
    }
    mutating func remove(_ id: ID) { items.removeAll { $0 == id } }
    /// The most recent item that is not `current` and still passes `isAlive`.
    func previous(excluding current: ID?, isAlive: (ID) -> Bool = { _ in true }) -> ID? {
        items.first { $0 != current && isAlive($0) }
    }
}

@MainActor
final class AppActivationHistory {
    static let shared = AppActivationHistory()
    private var ring = RecentRing<pid_t>()
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        if let front = NSWorkspace.shared.frontmostApplication { note(front) }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { AppActivationHistory.shared.note(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { AppActivationHistory.shared.ring.remove(pid) }
        })
    }

    private func note(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app.processIdentifier != getpid() else { return }
        ring.note(app.processIdentifier)
    }

    /// The apps activated most recently first, still running. Read-only, for
    /// the menu bar's tap-and-hold app switch (`AppCycle`).
    func recentPIDs() -> [pid_t] {
        ring.items.filter { NSRunningApplication(processIdentifier: $0).map { !$0.isTerminated } ?? false }
    }

    func previousApp() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return ring.previous(excluding: front) { pid in
            NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
        }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }
}

/// One entry of the on-screen window list, front to back.
struct OnScreenWindow: Equatable {
    var pid: pid_t
    var layer: Int
    var bounds: CGRect
    var alpha: Double

    static func current() -> [OnScreenWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let raw = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
            return OnScreenWindow(pid: pid, layer: layer, bounds: bounds, alpha: window[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The app whose normal window is topmost at `point` (global, top-left
    /// origin). Over the Dock, the menu bar or a panel the answer is nil, so a
    /// quit never reaches through to a window underneath.
    static func owner(at point: CGPoint, in windows: [OnScreenWindow], excluding own: pid_t) -> pid_t? {
        for window in windows where window.alpha > 0 && window.bounds.contains(point) {
            // 9.6.2: a window of AOM's own covers what is under it, as any does.
            // What AOM only draws over everything is higher up, and is no window.
            if window.pid == own {
                if (0...8).contains(window.layer) { return nil }
                continue
            }
            return window.layer == 0 ? window.pid : nil
        }
        return nil
    }
}

extension WindowGeometry {
    /// Keeps a window's place when it moves to another display: the same share
    /// of free space on each side, shrunk only when it does not fit.
    static func carried(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, target.width), height: min(window.height, target.height))
        func share(_ offset: CGFloat, _ free: CGFloat) -> CGFloat { free > 0 ? min(1, max(0, offset / free)) : 0.5 }
        let x = share(window.minX - source.minX, source.width - window.width)
        let y = share(window.minY - source.minY, source.height - window.height)
        return CGRect(x: (target.minX + x * (target.width - size.width)).rounded(),
                      y: (target.minY + y * (target.height - size.height)).rounded(),
                      width: size.width, height: size.height)
    }

    /// Left and right halves of a visible area; the right half takes any odd point.
    static func sideBySide(in visible: CGRect) -> (left: CGRect, right: CGRect) {
        let leftWidth = (visible.width / 2).rounded(.down)
        let left = CGRect(x: visible.minX, y: visible.minY, width: leftWidth, height: visible.height)
        return (left, CGRect(x: left.maxX, y: visible.minY, width: visible.width - leftWidth, height: visible.height))
    }

    static func titleMatches(_ title: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty, !title.isEmpty else { return false }
        if needle.contains("*") || needle.contains("?") {
            return WorkflowBranchCondition.wildcardMatches(needle.lowercased(), title.lowercased())
        }
        return title.localizedCaseInsensitiveContains(needle)
    }
}

// MARK: - Input sources and displays

enum InputSources {
    struct Source: Identifiable, Equatable {
        let id: String
        let name: String
    }

    static func enabled() -> [Source] { list().map(\.source) }

    private static func list() -> [(source: Source, ref: TISInputSource)] {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as [String: Any]
        guard let sources = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return sources.compactMap { ref in
            guard let id = property(ref, kTISPropertyInputSourceID) else { return nil }
            return (Source(id: id, name: property(ref, kTISPropertyLocalizedName) ?? id), ref)
        }
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyInputSourceID)
    }

    /// An empty request cycles to the next enabled source; otherwise an exact
    /// identifier wins over a case-insensitive name.
    static func target(for wanted: String?, in sources: [Source], current: String?) -> Source? {
        let request = (wanted ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sources.isEmpty else { return nil }
        if request.isEmpty {
            let index = sources.firstIndex { $0.id == current } ?? -1
            return sources[(index + 1) % sources.count]
        }
        return sources.first { $0.id == request } ?? sources.first { $0.name.caseInsensitiveCompare(request) == .orderedSame }
    }

    static func select(_ wanted: String?) -> Source? {
        let all = list()
        guard let chosen = target(for: wanted, in: all.map(\.source), current: currentID()),
              let ref = all.first(where: { $0.source == chosen })?.ref,
              TISSelectInputSource(ref) == noErr else { return nil }
        return chosen
    }
}

enum DisplayMirroring {
    /// The master each display should get: unmirror all when any display is in
    /// a mirror set, otherwise mirror every other display to the main one.
    static func plan(displays: [CGDirectDisplayID], main: CGDirectDisplayID, anyMirrored: Bool) -> [(CGDirectDisplayID, CGDirectDisplayID)] {
        displays.filter { $0 != main }.map { ($0, anyMirrored ? kCGNullDirectDisplay : main) }
    }

    static func toggle() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 1 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        let mirrored = displays.contains { CGDisplayIsInMirrorSet($0) != 0 }
        return DisplayControlService.configureDisplays { config in
            for (display, master) in plan(displays: displays, main: CGMainDisplayID(), anyMirrored: mirrored) {
                guard CGConfigureDisplayMirrorOfDisplay(config, display, master) == .success else { return false }
            }
            return true
        }
    }
}

// MARK: - OCR

enum ScreenTextSearch {
    /// Approximate box of `query` inside the first line that contains it, in
    /// the lines' pixel space. Glyphs are taken as evenly wide inside a line,
    /// which is close enough to click a word or a short phrase.
    static func locate(_ query: String, in lines: [TextLayoutLine]) -> CGRect? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        for line in lines {
            guard let range = line.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let total = CGFloat(max(1, line.text.count))
            let start = CGFloat(line.text.distance(from: line.text.startIndex, to: range.lowerBound))
            let length = CGFloat(line.text.distance(from: range.lowerBound, to: range.upperBound))
            return CGRect(x: line.box.minX + line.box.width * start / total, y: line.box.minY,
                          width: max(1, line.box.width * length / total), height: line.box.height)
        }
        return nil
    }

    /// Image pixels to global points (top-left origin) for a capture.
    static func globalPoint(_ pixel: CGPoint, imageSize: CGSize, globalRect: CGRect) -> CGPoint {
        guard imageSize.width > 0, imageSize.height > 0 else { return globalRect.origin }
        return CGPoint(x: globalRect.minX + pixel.x * globalRect.width / imageSize.width,
                       y: globalRect.minY + pixel.y * globalRect.height / imageSize.height)
    }
}

// MARK: - MIDI and OSC

enum MIDIMessage {
    enum Kind: String, CaseIterable, Identifiable {
        case noteOn, noteOff, controlChange, programChange
        var title: String {
            switch self {
            case .noteOn: return "Note On"
            case .noteOff: return "Note Off"
            case .controlChange: return "Control Change"
            case .programChange: return "Program Change"
            }
        }
    }

    /// MIDI 1.0 bytes. Channel is 1…16; numbers are clamped to 0…127.
    static func bytes(_ kind: Kind, channel: Int, number: Int, value: Int) -> [UInt8] {
        let channel = UInt8(min(16, max(1, channel)) - 1)
        let number = UInt8(min(127, max(0, number)))
        let value = UInt8(min(127, max(0, value)))
        switch kind {
        case .noteOn: return [0x90 | channel, number, value]
        case .noteOff: return [0x80 | channel, number, value]
        case .controlChange: return [0xB0 | channel, number, value]
        case .programChange: return [0xC0 | channel, number]
        }
    }

    /// A MIDI 1.0 channel-voice message as one Universal MIDI Packet word
    /// (message type 2, group 0), the form CoreMIDI's event lists carry.
    static func universalPacket(_ bytes: [UInt8]) -> UInt32 {
        let status = UInt32(bytes.first ?? 0)
        let data1 = UInt32(bytes.count > 1 ? bytes[1] : 0)
        let data2 = UInt32(bytes.count > 2 ? bytes[2] : 0)
        return 0x2000_0000 | (status << 16) | (data1 << 8) | data2
    }
}

/// AOM's virtual MIDI source, created on first use. Other apps see it as
/// "All of MacOS" in their MIDI input lists.
final class MIDIOutput {
    static let shared = MIDIOutput()
    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()

    func send(_ bytes: [UInt8]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if client == 0, MIDIClientCreateWithBlock("All of MacOS" as CFString, &client, nil) != noErr { client = 0; return false }
        if source == 0, MIDISourceCreateWithProtocol(client, "All of MacOS" as CFString, ._1_0, &source) != noErr { source = 0; return false }
        var list = MIDIEventList()
        var word = MIDIMessage.universalPacket(bytes)
        let packet = MIDIEventListInit(&list, ._1_0)
        // One word always fits an empty list, so the returned packet is not needed.
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
        return MIDIReceivedEventList(source, &list) == noErr
    }
}

enum OSCMessage {
    enum Argument: Equatable {
        case int(Int32), float(Float), string(String), bool(Bool)
        var tag: Character {
            switch self {
            case .int: return "i"
            case .float: return "f"
            case .string: return "s"
            case .bool(let value): return value ? "T" : "F"
            }
        }
    }

    static func isValidAddress(_ address: String) -> Bool {
        address.hasPrefix("/") && address.utf8.count <= 512
            && address.allSatisfy { $0.isASCII && !$0.isWhitespace && $0 != "#" && $0 != "," }
    }

    /// Whitespace-separated arguments. "Quoted text" is always a string;
    /// true/false become T/F; integers and decimals become i and f.
    static func arguments(from text: String) -> [Argument] {
        tokens(text).map { token, quoted in
            if quoted { return .string(token) }
            switch token.lowercased() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            default: break
            }
            if let integer = Int32(token) { return .int(integer) }
            if token.contains(where: { ".eE".contains($0) }), let number = Float(token), number.isFinite { return .float(number) }
            return .string(token)
        }
    }

    static func tokens(_ text: String) -> [(String, Bool)] {
        var result: [(String, Bool)] = []
        var current = ""
        var quoted = false
        var wasQuoted = false
        var escaping = false
        for character in text {
            if escaping { current.append(character); escaping = false; continue }
            if quoted {
                if character == "\\" { escaping = true }
                else if character == "\"" { quoted = false }
                else { current.append(character) }
                continue
            }
            if character == "\"" { quoted = true; wasQuoted = true; continue }
            if character.isWhitespace {
                if !current.isEmpty || wasQuoted { result.append((current, wasQuoted)) }
                current = ""; wasQuoted = false
                continue
            }
            current.append(character)
        }
        if !current.isEmpty || wasQuoted { result.append((current, wasQuoted)) }
        return result
    }

    /// OSC 1.0 packet: padded address, type tags, then big-endian arguments.
    static func encode(address: String, arguments: [Argument]) -> Data? {
        guard isValidAddress(address) else { return nil }
        var data = Data()
        func append(_ string: String) {
            var bytes = Array(string.utf8.filter { $0 != 0 })
            bytes.append(0)
            while bytes.count % 4 != 0 { bytes.append(0) }
            data.append(contentsOf: bytes)
        }
        append(address)
        append("," + String(arguments.map(\.tag)))
        for argument in arguments {
            switch argument {
            case .int(let value): withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
            case .float(let value): withUnsafeBytes(of: value.bitPattern.bigEndian) { data.append(contentsOf: $0) }
            case .string(let value): append(value)
            case .bool: break
            }
        }
        return data
    }

    static func send(_ data: Data, host: String, port: Int, completion: @escaping (Bool) -> Void) {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0, !host.isEmpty else {
            completion(false); return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .udp)
        let queue = DispatchQueue(label: "com.kyw.allofmacos.osc")
        var finished = false
        func finish(_ ok: Bool) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            DispatchQueue.main.async { completion(ok) }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: connection.send(content: data, completion: .contentProcessed { error in finish(error == nil) })
            case .failed, .waiting: finish(false)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { finish(false) }
    }
}

enum ColorHex {
    static func string(_ color: NSColor) -> String {
        // Pattern and catalog colors without an sRGB form would raise on component access.
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ component: CGFloat) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(srgb.redComponent), byte(srgb.greenComponent), byte(srgb.blueComponent))
    }
}

// MARK: - Safe DDC input targeting

/// Never choose a random external monitor when a KVM shortcut lacks a target:
/// switching the wrong input could leave a machine without a visible display.
enum DisplayInputTargeting {
    struct Screen {
        var id: CGDirectDisplayID
        var frame: CGRect
    }

    static func choose(externalIDs: [CGDirectDisplayID], screens: [Screen],
                       pointer: CGPoint, focusedScreenID: CGDirectDisplayID?) -> CGDirectDisplayID? {
        // Exact hit wins; the second pass accepts a one-point screen corner.
        if let exact = screens.first(where: { externalIDs.contains($0.id) && NSMouseInRect(pointer, $0.frame, false) }) {
            return exact.id
        }
        if let edge = screens.first(where: { externalIDs.contains($0.id) &&
            $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }) { return edge.id }
        if let focusedScreenID, externalIDs.contains(focusedScreenID) { return focusedScreenID }
        return externalIDs.count == 1 ? externalIDs[0] : nil
    }

    /// AX window bounds use top-left coordinates. A bounded AX read is only
    /// needed when the pointer is on the Mac's internal display and there are
    /// multiple external outputs. It never activates an app or changes focus.
    static func focusedWindowScreenID(screens: [Screen], primaryHeight: CGFloat) -> CGDirectDisplayID? {
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let element = AOMAX.element(app, kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.15)
        guard let frame = AOMAX.frame(of: element),
              frame.size.width > 0, frame.size.height > 0 else { return nil }
        let origin = frame.origin, extent = frame.size
        let centre = CGPoint(x: origin.x + extent.width / 2,
                             y: primaryHeight - origin.y - extent.height / 2)
        return screens.first(where: { $0.frame.contains(centre) })?.id
    }
}

// MARK: - Dispatcher

enum ParityActions {
    static let handled: Set<ActionType> = [
        .saveSelectedText, .transformSelectedText, .searchSelectedText, .speakSelectedText,
        .pasteClipboardItem, .transformClipboardText, .saveClipboard, .restoreClipboard, .clearClipboard,
        .chooseMenuItem, .showContextMenu, .activatePreviousApp, .quitAppUnderCursor, .hideAppUnderCursor,
        .activateWindowByTitle, .minimizeAppWindows, .gatherWindowsToPointerDisplay, .tileFrontWindowsSideBySide,
        .switchInputSource, .setSoundInput, .toggleDisplayMirroring, .setDisplayInputSource, .toggleXDRBrightness, .ejectAllDisks, .toggleDockAutoHide,
        .bluetoothDevice, .setWiFiPower, .setBluetoothPower, .setAirplaneMode, .dismissNotifications, .showEmojiPicker,
        .showMenuBarStrip,
        .recognizeScreenText, .sendMIDI, .sendOSC, .pickScreenColor, .hapticFeedback, .postDistributedNotification,
        .restartRecording, .runScene, .convertKeyboardLayout]

    static func handles(_ type: ActionType) -> Bool { handled.contains(type) }

    /// The monitor input a step without one switches to: HDMI 1. A new step
    /// showed it and failed, and it couldn't be chosen, being chosen already.
    static let defaultDisplayInput = 0x11

    @MainActor private static var savedClipboard: PasteboardSnapshot?
    @MainActor private static let synthesizer = AVSpeechSynthesizer()
    @MainActor private static var sampler: NSColorSampler?

    static func perform(_ action: TriggerAction, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        let work = { MainActor.assumeIsolated { dispatch(action, isCancelled: isCancelled, completion: completion) } }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private static func log(_ message: String, error: Bool = true) {
        GestureLog.shared.logFromAnyThread(message, level: error ? .error : .action)
    }

    private static func needsAccessibility(_ completion: (Bool) -> Void) -> Bool {
        guard AXIsProcessTrusted() else {
            log("This step needs Accessibility permission for AOM.")
            completion(false); return true
        }
        return false
    }

    @MainActor
    private static func dispatch(_ action: TriggerAction, isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard !isCancelled() else { completion(false); return }
        let p = action.parameters
        switch action.actionType {
        // Selected text
        case .saveSelectedText:
            let name = nonEmpty(p.variableName) ?? "selection"
            SelectedTextReader.read { text in
                guard let text, !text.isEmpty else { log("No selected text"); completion(false); return }
                if text.count > 512 { log("Selected text was shortened to 512 characters for the variable", error: false) }
                completion(WorkflowVariables.set(name, value: TextActionSupport.variableValue(text)))
            }
        case .transformSelectedText:
            guard let transform = TextTransform(rawValue: p.textTransform ?? "") else { log("Choose a text transform"); completion(false); return }
            SelectedTextReader.read { text in
                guard let text, !text.isEmpty, !isCancelled() else { log("No selected text"); completion(false); return }
                let result = transform.apply(text)
                guard result != text else { completion(true); return }
                ExtendedActions.pasteString(result, completion)
            }
        case .searchSelectedText:
            let template = nonEmpty(p.url) ?? TextActionSupport.defaultSearchURL
            SelectedTextReader.read { text in
                guard let text, let url = TextActionSupport.searchURL(template: template, query: text) else {
                    log("No selected text to search for"); completion(false); return
                }
                completion(NSWorkspace.shared.open(url))
            }
        case .speakSelectedText:
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate); completion(true); return }
            SelectedTextReader.read { text in
                guard let text, !text.isEmpty else { log("No selected text to speak"); completion(false); return }
                synthesizer.speak(AVSpeechUtterance(string: String(text.prefix(20_000))))
                completion(true)
            }

        // Clipboard
        case .pasteClipboardItem: pasteHistoryItem(p, completion)
        case .transformClipboardText:
            let pasteboard = NSPasteboard.general
            guard let transform = TextTransform(rawValue: p.textTransform ?? ""),
                  let text = pasteboard.string(forType: .string) else { log("The clipboard holds no text"); completion(false); return }
            pasteboard.clearContents()
            completion(pasteboard.setString(transform.apply(text), forType: .string))
        case .saveClipboard:
            PasteboardSnapshot.capture(.general) { copy in
                guard let copy else { log("The clipboard changed while it was being saved"); completion(false); return }
                savedClipboard = copy
                completion(true)
            }
        case .restoreClipboard:
            guard let saved = savedClipboard else { log("Nothing was saved with Save Clipboard Contents"); completion(false); return }
            let restored = saved.restore(to: .general)
            // 9.2: the clipboard has it again; a large copy isn't kept beside it until AOM quits.
            if restored, saved.size > 16 << 20 { savedClipboard = nil }
            completion(restored)
        case .clearClipboard:
            NSPasteboard.general.clearContents()
            completion(true)

        // Menus and apps
        case .chooseMenuItem:
            if needsAccessibility(completion) { return }
            guard let path = nonEmpty(p.menuPath) else { log("Enter a menu path such as File > Save"); completion(false); return }
            guard let app = application(bundleID: p.targetApplicationBundleID) else { log("The app is not running"); completion(false); return }
            let pid = app.processIdentifier
            ask(pid: pid, { MenuPath.choose(path, pid: pid) }) { problem in
                if let problem { log(problem) }
                completion(problem == nil)
            }
        case .showContextMenu:
            if needsAccessibility(completion) { return }
            showContextMenu(completion)
        case .activatePreviousApp:
            guard let app = AppActivationHistory.shared.previousApp() else { log("No previous app"); completion(false); return }
            if app.isHidden { app.unhide() }
            completion(app.activate())
        case .quitAppUnderCursor, .hideAppUnderCursor:
            let point = CGEvent(source: nil)?.location ?? .zero
            guard let pid = OnScreenWindow.owner(at: point, in: OnScreenWindow.current(), excluding: getpid()),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  app.bundleIdentifier != "com.apple.finder" || action.actionType == .hideAppUnderCursor else {
                log("No app window under the pointer"); completion(false); return
            }
            completion(action.actionType == .quitAppUnderCursor ? app.askToQuit() : app.hide())

        // Windows
        case .activateWindowByTitle:
            if needsAccessibility(completion) { return }
            guard let query = nonEmpty(p.windowTitleQuery) else { log("Enter part of the window title"); completion(false); return }
            activateWindow(titleMatching: query, bundleID: nonEmpty(p.targetApplicationBundleID), completion)
        case .minimizeAppWindows:
            if needsAccessibility(completion) { return }
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { completion(false); return }
            ask({ minimizeWindows(pid: pid) }) { count, failed in
                if failed > 0 { log("\(failed) of \(count) windows could not be minimized") }
                completion(ActionOutcome.batch(attempted: count, failed: failed))
            }
        case .gatherWindowsToPointerDisplay:
            if needsAccessibility(completion) { return }
            gatherWindows(completion)
        case .tileFrontWindowsSideBySide:
            if needsAccessibility(completion) { return }
            tileFrontWindows(completion)

        // System
        case .switchInputSource:
            guard let source = InputSources.select(p.inputSourceID) else { log("Input source not found or not enabled"); completion(false); return }
            GestureHUD.shared.show(title: source.name, icon: "globe")
            completion(true)
        case .setSoundInput:
            let uid = p.audioInputUID ?? ""
            guard AudioOutputService.inputDevices().contains(where: { $0.uid == uid }) else { log("Choose a connected input device"); completion(false); return }
            guard AudioOutputService.selectInput(uid: uid) else { log("macOS did not switch the input device"); completion(false); return }
            completion(true)
        case .toggleDisplayMirroring:
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = DisplayMirroring.toggle()
                DispatchQueue.main.async {
                    if !ok { log("Mirroring needs two or more displays") }
                    completion(ok)
                }
            }
        case .setDisplayInputSource:
            // 9.3.1: what the form shows until another one is chosen.
            let number = p.displayInputCode ?? defaultDisplayInput
            guard (0...65535).contains(number), MonitorVCP.validInputSource(UInt16(number)) else {
                log("Choose a valid monitor DDC input source"); completion(false); return
            }
            let externals = DisplayControlService.displays().filter { !$0.isBuiltIn }
            let screens: [DisplayInputTargeting.Screen] = NSScreen.screens.compactMap { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
                return .init(id: id, frame: screen.frame)
            }
            let pointer = NSEvent.mouseLocation
            let hitsExternal = screens.contains { external in
                externals.contains(where: { $0.displayID == external.id }) &&
                    external.frame.insetBy(dx: -1, dy: -1).contains(pointer)
            }
            let focused = !hitsExternal && externals.count > 1
                ? DisplayInputTargeting.focusedWindowScreenID(screens: screens,
                    primaryHeight: NSScreen.screens.first?.frame.maxY ?? 0) : nil
            guard let selectedID = DisplayInputTargeting.choose(
                externalIDs: externals.map(\.displayID), screens: screens,
                pointer: pointer, focusedScreenID: focused) else {
                log("Point at the intended external monitor, or focus a window on it before switching inputs")
                completion(false)
                return
            }
            let accepted = MonitorControls.shared.requestRaw(selectedID, .inputSource, UInt16(number)) { result in
                if result != .applied { log("Monitor DDC input switch was not acknowledged; check DDC/CI support") }
                completion(result == .applied)
            }
            if !accepted { log("No writable DDC input control for this display"); completion(false) }
        case .toggleXDRBrightness:
            // The unverified transparent Metal overlay technique does not
            // unlock panel backlight output; refuse until validated on real XDR hardware.
            log("XDR extra brightness requires verified built-in Liquid Retina XDR hardware control")
            completion(false)
        case .ejectAllDisks: ejectAll(completion)
        case .toggleDockAutoHide:
            let value: String
            switch p.switchMode ?? "toggle" {
            case "on": value = "true"
            case "off": value = "false"
            default: value = "not autohide"
            }
            let script = "tell application \"System Events\" to tell dock preferences to set autohide to \(value)"
            // Apple Events failures explained, -600 asked once more.
            AppleEventScripts.run(script, action: "Dock hiding", timeout: 10, completion: completion)
        case .bluetoothDevice: bluetooth(p, completion)
        case .setWiFiPower:
            guard let interface = CWWiFiClient.shared().interface() else { log("No Wi-Fi interface"); completion(false); return }
            let on: Bool
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = !interface.powerOn()
            }
            do {
                try interface.setPower(on)
                GestureHUD.shared.show(title: on ? "Wi-Fi On" : "Wi-Fi Off", icon: on ? "wifi" : "wifi.slash")
                completion(true)
            } catch { log("Wi-Fi: \(error.localizedDescription)"); completion(false) }
        case .setBluetoothPower:
            let on: Bool
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = !AOMRadios.bluetoothOn
            }
            let done = AOMRadios.setBluetooth(on)
            if done { GestureHUD.shared.show(title: on ? "Bluetooth On" : "Bluetooth Off", icon: "dot.radiowaves.left.and.right") }
            else { log("Bluetooth power didn't change") }
            completion(done)
        case .setAirplaneMode:
            let on: Bool?
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = nil
            }
            // 7.5 (Codex D02): the HUD, the log and the result say the same thing.
            AOMRadios.setAirplaneModeInBackground(on) { outcome in
                if !outcome.succeeded { log("Airplane Mode: \(outcome.title). \(outcome.detail ?? "")") }
                GestureHUD.shared.show(title: outcome.title, detail: outcome.detail,
                                       icon: outcome.succeeded ? (outcome.on ? "airplane" : "wifi") : "exclamationmark.triangle")
                completion(outcome.succeeded)
            }
        case .showMenuBarStrip:
            MenuBarStripController.shared.toggle()
            completion(true)
        case .dismissNotifications:
            NotificationDismisser.dismissAllInBackground { closed in
                switch closed {
                case .success(let count):
                    GestureHUD.shared.show(title: count == 0 ? "No Notifications" : "Closed \(count) Notification\(count == 1 ? "" : "s")", icon: "bell.slash")
                    completion(true)
                case .failure(let error):
                    log(error.message)
                    completion(false)
                }
            }
        case .showEmojiPicker:
            MenuBarExtras.pressMenuItem(AppKitMenuTitles.emojiAndSymbols) { pressed in
                completion(pressed || SyntheticInput.key(49, flags: [.maskControl, .maskCommand]))
            }

        // Utility
        case .recognizeScreenText: recognizeScreenText(p, isCancelled: isCancelled, completion)
        case .sendMIDI:
            let kind = MIDIMessage.Kind(rawValue: p.midiMessage ?? "") ?? .noteOn
            let bytes = MIDIMessage.bytes(kind, channel: p.midiChannel ?? 1, number: p.midiNumber ?? 60, value: p.midiValue ?? 100)
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = MIDIOutput.shared.send(bytes)
                DispatchQueue.main.async {
                    if !ok { log("MIDI message could not be sent") }
                    completion(ok)
                }
            }
        case .sendOSC:
            guard let data = OSCMessage.encode(address: nonEmpty(p.oscAddress) ?? "/aom", arguments: OSCMessage.arguments(from: p.text ?? "")) else {
                log("OSC address must start with /"); completion(false); return
            }
            OSCMessage.send(data, host: nonEmpty(p.oscHost) ?? "127.0.0.1", port: p.oscPort ?? 8000) { ok in
                if !ok { log("OSC message could not be sent") }
                completion(ok)
            }
        case .pickScreenColor:
            let picker = NSColorSampler()
            sampler = picker
            picker.show { color in
                AOMMain.async {
                    sampler = nil
                    guard let color else { completion(false); return }
                    let hex = ColorHex.string(color)
                    AOMPlainText.write(hex)
                    if let name = nonEmpty(p.variableName) { WorkflowVariables.set(name, value: hex) }
                    GestureHUD.shared.show(title: "Color Copied", detail: hex, icon: "eyedropper")
                    completion(true)
                }
            }
        case .hapticFeedback:
            let pattern: NSHapticFeedbackManager.FeedbackPattern
            switch p.hapticPattern {
            case "alignment": pattern = .alignment
            case "levelChange": pattern = .levelChange
            default: pattern = .generic
            }
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
            completion(true)
        case .postDistributedNotification:
            guard let name = nonEmpty(p.notificationName) else { log("Enter a notification name"); completion(false); return }
            DistributedNotificationCenter.default().postNotificationName(NSNotification.Name(name), object: nonEmpty(p.text),
                                                                          userInfo: nil, deliverImmediately: true)
            completion(true)
        case .restartRecording:
            guard ScreenRecordingService.shared.isRecording else { log("No screen recording in progress"); completion(false); return }
            ScreenRecordingService.shared.restartRecording()
            completion(true)
        // 7.22
        case .runScene:
            let scenes = SceneStore.shared.scenes
            guard let scene = scenes.first(where: { $0.id.uuidString == p.sceneID })
                    ?? scenes.first(where: { $0.name.caseInsensitiveCompare(nonEmpty(p.sceneName) ?? "\u{0}") == .orderedSame }) else {
                log("Choose a scene to run"); completion(false); return
            }
            guard !SceneRunner.shared.isRunning else { log("A scene is already running"); completion(false); return }
            SceneRunner.shared.run(scene) { results in
                completion(!results.contains { $0.isFailure })
            }
        case .convertKeyboardLayout:
            KeyboardLayoutFixer.run(isCancelled: isCancelled) { ok, message in
                if let message { log(message, error: !ok) }
                completion(ok)
            }
        default:
            completion(false)
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    @MainActor
    private static func application(bundleID: String?) -> NSRunningApplication? {
        if let bundleID = nonEmpty(bundleID) {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        }
        return NSWorkspace.shared.frontmostApplication
    }

    // MARK: Clipboard

    @MainActor
    private static func pasteHistoryItem(_ p: ActionParameters, _ completion: @escaping (Bool) -> Void) {
        let store = ClipboardStore.shared
        var pool = store.visibleEntries()
        if let name = nonEmpty(p.pinboardName) {
            guard let board = store.boards.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                log("No pinboard named “\(name)”"); completion(false); return
            }
            pool = store.filtered(board: board.id)
        }
        let index = (p.clipboardItemIndex ?? 1) - 1
        guard pool.indices.contains(index) else { log("The clipboard history has no item \(index + 1)"); completion(false); return }
        guard let target = NSWorkspace.shared.frontmostApplication, target.processIdentifier != getpid(),
              AXIsProcessTrusted(), !ScreenLock.isLocked, !PresetManager.isUIPreview, !PresetManager.isRunningTests else {
            log("Direct paste is unavailable. Clipboard unchanged."); completion(false); return
        }
        let entry = pool[index]
        let originalVersion = NSPasteboard.general.changeCount
        Task { @MainActor in
            let canCommit = {
                ClipboardStackPasteMonitor.isFrontmost(target) && !ScreenLock.isLocked && AXIsProcessTrusted()
                    && store.entries.first(where: { $0.id == entry.id })?.contentVersion == entry.contentVersion
            }
            guard NSPasteboard.general.changeCount == originalVersion, canCommit() else { completion(false); return }
            do {
                let version = try await store.writeAsync(entryIDs: [entry.id],
                    plainText: store.settings.pastesPlainText(into: target.bundleIdentifier, explicitPlainText: p.pastePlainText),
                    playSound: false, shouldCommit: canCommit)
                // Never activate a different app and never post a global ⌘V.
                // The clipboard may have a newer copy by the time delivery resumes.
                let result = await ClipboardPasteDelivery.deliver(version: version, environment: .init(
                    relinquishFocus: {},
                    targetIsAlive: { !target.isTerminated && !ScreenLock.isLocked },
                    targetIsFrontmost: { ClipboardStackPasteMonitor.isFrontmost(target) },
                    activateTarget: { false },
                    clipboardVersion: { NSPasteboard.general.changeCount },
                    send: { ClipboardStackPasteMonitor.sendPaste(to: target) }), attempts: 1)
                if result != .pasted { log("Paste cancelled: the original destination or clipboard is no longer available.") }
                completion(result == .pasted)
            } catch is CancellationError {
                completion(false)
            } catch {
                log("Clipboard item could not be written: \(error.localizedDescription)"); completion(false)
            }
        }
    }

    // MARK: Menus and windows

    /// Questions to other apps, in the background and with a limit in `work`.
    /// 9.2 (re-review 13-9): they were asked on the main thread without one,
    /// so an app that hung, or one that answers when its menu or dialog is
    /// closed again, held all of AOM. AOM's own answers (`pid`) stay there.
    @MainActor
    private static func ask<Answer>(pid: pid_t? = nil, _ work: @escaping () -> Answer, then: @escaping @MainActor (Answer) -> Void) {
        if pid == getpid() { then(work()); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = work()
            AOMMain.async { then(answer) }
        }
    }

    @MainActor
    private static func showContextMenu(_ completion: @escaping (Bool) -> Void) {
        let point = CGEvent(source: nil)?.location ?? .zero
        guard let pid = OnScreenWindow.current().first(where: { $0.alpha > 0 && $0.bounds.contains(point) })?.pid, pid != getpid() else {
            completion(secondaryClick(at: point)); return
        }
        ask({ menuShown(at: point, by: pid) }) { shown in completion(shown || secondaryClick(at: point)) }
    }

    /// Whether what lies at `point` showed its menu, or the thing around it.
    private static func menuShown(at point: CGPoint, by pid: pid_t) -> Bool {
        let limit = AXDeadline(perRequest: 0.25, budget: 0.6), app = AOMAX.app(pid)
        var hit: AXUIElement?
        guard limit.allow(app), AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { return false }
        for _ in 0..<6 {
            guard limit.allow(current) else { return false }
            if AX.actions(current).contains(kAXShowMenuAction as String) {
                // Many apps answer when their menu is closed again.
                let answer = AXUIElementPerformAction(current, kAXShowMenuAction as CFString)
                return answer == .success || answer == .cannotComplete
            }
            guard limit.allow(current), let parent = AX.element(current, kAXParentAttribute) else { return false }
            current = parent
        }
        return false
    }

    /// Elements without AXShowMenu still answer a secondary click.
    @MainActor
    private static func secondaryClick(at point: CGPoint) -> Bool {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right),
              let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right) else { return false }
        // Always post the release too, whatever the press reported.
        let pressed = SyntheticInput.post(down), released = SyntheticInput.post(up)
        return pressed && released
    }

    @MainActor
    private static func activateWindow(titleMatching query: String, bundleID: String?, _ completion: @escaping (Bool) -> Void) {
        var apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && (bundleID == nil || $0.bundleIdentifier == bundleID)
        }
        // Recently used apps first, so the most likely window wins a tie.
        // 9.3.1: all of them; it was the one in front, then the order of launch.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        apps = byRecentUse(apps, id: \.processIdentifier, recent: [front].compactMap { $0 } + AppActivationHistory.shared.recentPIDs())
        ask({ window(titleMatching: query, of: apps) }) { found in
            guard let found else { log("No window title matches “\(query)”"); completion(false); return }
            if found.app.isHidden { found.app.unhide() }
            // It has just answered; this is for one that begins to hang.
            AXUIElementSetMessagingTimeout(found.window, 0.25)
            AXUIElementPerformAction(found.window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(found.window, kAXMainAttribute as CFString, kCFBooleanTrue)
            completion(found.app.activate())
        }
    }

    /// Pure: `items` in the order of `recent`, then the others as they were.
    static func byRecentUse<Item>(_ items: [Item], id: (Item) -> pid_t, recent: [pid_t]) -> [Item] {
        let places = items.map { item in recent.firstIndex(of: id(item)) ?? Int.max }
        return items.indices.sorted { (places[$0], $0) < (places[$1], $1) }.map { items[$0] }
    }

    /// The first window whose title matches, out of the Dock again.
    private static func window(titleMatching query: String, of apps: [NSRunningApplication]) -> (app: NSRunningApplication, window: AXUIElement)? {
        let limit = AXDeadline(perRequest: 0.25, budget: 2)
        for app in apps {
            for window in AX.windows(pid: app.processIdentifier, within: limit)
            where limit.allow(window) && WindowGeometry.titleMatches(AX.string(window, kAXTitleAttribute) ?? "", query: query) {
                if limit.allow(window), AX.bool(window, kAXMinimizedAttribute) == true {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                return (app, window)
            }
        }
        return nil
    }

    private static func minimizeWindows(pid: pid_t) -> (count: Int, failed: Int) {
        let limit = AXDeadline(perRequest: 0.5, budget: 3)
        let windows = AX.windows(pid: pid, within: limit).filter {
            limit.allow($0) && AX.isStandardWindow($0) && AX.bool($0, kAXMinimizedAttribute) != true
        }
        let failed = windows.filter { window in
            guard limit.allow(window) else { return true }
            let answer = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return answer != .success && answer != .cannotComplete
        }
        return (windows.count, failed.count)
    }

    @MainActor
    private static func gatherWindows(_ completion: @escaping (Bool) -> Void) {
        let manager = WindowManager.shared
        let displays = manager.screens()
        let point = CGEvent(source: nil)?.location ?? .zero
        guard let target = displays.firstIndex(where: { $0.frame.contains(point) }) else { completion(false); return }
        manager.readWindows { windows in
            guard let windows else { completion(false); return }
            let placements = windows.compactMap { window -> (WindowManager.Target, CGRect)? in
                guard let source = WindowGeometry.screenIndex(for: window.frame, screens: displays.map(\.frame)), source != target else { return nil }
                return (window.target, WindowGeometry.carried(window.frame, from: displays[source].visible, to: displays[target].visible))
            }
            guard !placements.isEmpty else { log("Every window is already on this display", error: false); completion(true); return }
            manager.applyPlacements(placements) { moved, failed in
                log("Gathered \(moved) windows\(failed > 0 ? ", \(failed) could not move" : "")", error: failed > 0)
                // Some windows left behind is a failure, not a success (3.3.1, alongside audit F09).
                completion(ActionOutcome.batch(attempted: moved + failed, failed: failed))
            }
        }
    }

    @MainActor
    private static func tileFrontWindows(_ completion: @escaping (Bool) -> Void) {
        let manager = WindowManager.shared
        manager.readWindows { windows in
            guard let windows else { completion(false); return }
            var picked: [WindowManager.OpenWindow] = []
            for window in OnScreenWindow.current() where window.layer == 0 && window.pid != getpid() {
                guard let match = windows.first(where: { candidate in
                    candidate.target.pid == window.pid && WindowGeometry.close(candidate.frame, window.bounds)
                        && !picked.contains(where: { $0.target === candidate.target })
                }) else { continue }
                picked.append(match)
                if picked.count == 2 { break }
            }
            let displays = manager.screens()
            guard picked.count == 2,
                  let index = WindowGeometry.screenIndex(for: picked[0].frame, screens: displays.map(\.frame)) else {
                log("Two accessible windows are needed"); completion(false); return
            }
            let halves = WindowGeometry.sideBySide(in: displays[index].visible)
            let margin = TitleBarWindowSnap.margin()
            manager.applyPlacements([(picked[0].target, WindowGeometry.inset(halves.left, margin: margin)),
                                     (picked[1].target, WindowGeometry.inset(halves.right, margin: margin))]) { moved, _ in completion(moved == 2) }
        }
    }

    // MARK: System

    @MainActor
    private static func ejectAll(_ completion: @escaping (Bool) -> Void) {
        let keys: Set<URLResourceKey> = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey,
                                         .volumeIsRootFileSystemKey, .volumeIsInternalKey]
        DispatchQueue.global(qos: .userInitiated).async {
            let volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? [])
                .filter { url in
                    guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsRootFileSystem != true else { return false }
                    return values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsLocal == false
                }
            var failed: [String] = []
            for volume in volumes {
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume) }
                catch {
                    // 9.3.1: a disk with two volumes goes with the first, and
                    // the step failed for the second, gone by then.
                    if FileManager.default.fileExists(atPath: volume.path) { failed.append(volume.lastPathComponent) }
                }
            }
            DispatchQueue.main.async {
                if volumes.isEmpty { GestureHUD.shared.show(title: "No Disks to Eject", icon: "eject") }
                else if failed.isEmpty { GestureHUD.shared.show(title: "Ejected \(volumes.count) Disk\(volumes.count == 1 ? "" : "s")", icon: "eject") }
                else { log("Could not eject: \(failed.joined(separator: ", ")) — a file may be open") }
                completion(failed.isEmpty)
            }
        }
    }

    @MainActor
    private static func bluetooth(_ p: ActionParameters, _ completion: @escaping (Bool) -> Void) {
        guard let wanted = nonEmpty(p.bluetoothDevice) else { log("Choose a paired Bluetooth device"); completion(false); return }
        let mode = p.switchMode ?? "toggle"
        DispatchQueue.global(qos: .userInitiated).async {
            let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
            let address = wanted.replacingOccurrences(of: ":", with: "-").lowercased()
            guard let device = devices.first(where: {
                $0.name?.caseInsensitiveCompare(wanted) == .orderedSame || $0.addressString?.lowercased() == address
            }) else {
                DispatchQueue.main.async { log("No paired Bluetooth device named “\(wanted)”"); completion(false) }
                return
            }
            let connect = mode == "on" || (mode == "toggle" && !device.isConnected())
            let result = connect ? device.openConnection() : device.closeConnection()
            DispatchQueue.main.async {
                let ok = result == kIOReturnSuccess
                if ok { GestureHUD.shared.show(title: "\(device.name ?? wanted) \(connect ? "Connected" : "Disconnected")", icon: "antenna.radiowaves.left.and.right") }
                else { log("Bluetooth \(connect ? "connect" : "disconnect") failed (\(String(format: "0x%08X", result)))") }
                completion(ok)
            }
        }
    }

    static func pairedBluetoothNames() -> [String] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).compactMap(\.name).sorted()
    }

    // MARK: OCR

    @MainActor
    private static func recognizeScreenText(_ p: ActionParameters, isCancelled: @escaping () -> Bool, _ completion: @escaping (Bool) -> Void) {
        guard ScreenCaptureService.hasPermission else { log("Finding text needs Screen Recording permission"); completion(false); return }
        let click = p.imageMatchClick ?? false
        if click, needsAccessibility(completion) { return }
        let point = CGEvent(source: nil)?.location ?? .zero
        let bounds = NSScreen.screens.compactMap { screen -> CGRect? in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayBounds($0.uint32Value) }
        }
        guard let display = bounds.first(where: { $0.contains(point) }) ?? bounds.first else { completion(false); return }
        let name = nonEmpty(p.variableName) ?? "screenText"
        let query = nonEmpty(p.text)
        Task { @MainActor in
            do {
                let capture = try await ScreenCaptureService.shared.captureArea(display, showsCursor: false, pixelSnap: true)
                let result = try await TextRecognitionService.recognize(capture.image, options: TextRecognitionOptions.fromSettings())
                guard !isCancelled() else { completion(false); return }
                guard let query else {
                    WorkflowVariables.set(name, value: TextActionSupport.variableValue(result.text))
                    completion(!result.text.isEmpty)
                    return
                }
                guard let box = ScreenTextSearch.locate(query, in: result.lines) else {
                    WorkflowVariables.set(name, value: "false")
                    log("“\(query)” is not on screen", error: false)
                    completion(false)
                    return
                }
                let target = ScreenTextSearch.globalPoint(CGPoint(x: box.midX, y: box.midY),
                                                          imageSize: CGSize(width: capture.image.width, height: capture.image.height),
                                                          globalRect: capture.globalRect)
                WorkflowVariables.set([(name, "true"), (name + "_x", String(format: "%.1f", target.x)),
                                       (name + "_y", String(format: "%.1f", target.y))])
                if click {
                    guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: target, mouseButton: .left),
                          let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: target, mouseButton: .left) else {
                        completion(false); return
                    }
                    let pressed = SyntheticInput.post(down), released = SyntheticInput.post(up)
                    completion(pressed && released)
                    return
                }
                completion(true)
            } catch {
                log("Text search: \(error.localizedDescription)")
                completion(false)
            }
        }
    }
}
