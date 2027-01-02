import CoreGraphics
import Foundation

/// 9.4 (Save What's Open): what was open besides the apps themselves, kept in
/// a scene so that it can come back.
public struct SceneContents: Codable, Hashable, Sendable {
    public struct Tab: Codable, Hashable, Sendable {
        public var title: String
        public var url: String
        /// Tabs with the same number were in one window.
        public var window: Int
        public init(title: String, url: String, window: Int) { self.title = title; self.url = url; self.window = window }
    }

    public struct Browser: Codable, Hashable, Sendable {
        public var bundleID: String
        public var name: String
        public var tabs: [Tab]
        public init(bundleID: String, name: String, tabs: [Tab]) { self.bundleID = bundleID; self.name = name; self.tabs = tabs }
    }

    /// The files of one app, or the folders of one terminal, front one first.
    public struct Paths: Codable, Hashable, Sendable {
        public var bundleID: String
        public var name: String
        public var paths: [String]
        public init(bundleID: String, name: String, paths: [String]) { self.bundleID = bundleID; self.name = name; self.paths = paths }
    }

    public var browsers: [Browser] = []
    /// Finder windows, the front one first.
    public var folders: [String] = []
    public var documents: [Paths] = []
    public var terminals: [Paths] = []
    public var windows: [SavedWindowPlacement] = []

    public init() {}

    public var isEmpty: Bool { browsers.isEmpty && folders.isEmpty && documents.isEmpty && terminals.isEmpty && windows.isEmpty }

    /// Apps that come with something to open, so they aren't opened twice.
    public var opensApps: Set<String> { Set(browsers.map(\.bundleID) + documents.map(\.bundleID) + terminals.map(\.bundleID)) }

    /// Pure: what of `wanted` isn't among `present`. The same folder twice is
    /// two windows.
    public static func missing<Value: Hashable>(_ wanted: [Value], present: [Value]) -> [Value] {
        var left = present.reduce(into: [Value: Int]()) { $0[$1, default: 0] += 1 }
        return wanted.filter { value in
            guard let count = left[value], count > 0 else { return true }
            left[value] = count - 1
            return false
        }
    }

    /// Pure: only pages of the web are opened again.
    public static func isPage(_ url: String) -> Bool {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && parts.host?.isEmpty == false
    }

    /// For HTTP(S), the empty path and "/" at the origin are equivalent
    /// (RFC 9110 §4.2.3). A trailing slash on a non-root path is not generally
    /// equivalent: /folder and /folder/ can identify different resources.
    /// Preserve query and fragment exactly rather than guessing redirects.
    public static func key(_ url: String) -> String {
        guard isPage(url), let parts = URLComponents(string: url), parts.percentEncodedPath == "/",
              parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil, url.hasSuffix("/") else { return url }
        return String(url.dropLast())
    }

    // MARK: AppleScript that opens pages

    /// Pure: `pages` in windows as they were. A browser that has just started
    /// has one empty window, which takes the first of them.
    public static func openScript(_ pages: [Tab], in bundleID: String) -> String? {
        let groups = Dictionary(grouping: pages.filter { isPage($0.url) }, by: \.window).sorted { $0.key > $1.key }.map { $0.value.map(\.url) }
        guard !groups.isEmpty else { return nil }
        var lines = ["tell application id \(quoted(bundleID))"]
        for (index, urls) in groups.enumerated() {
            let first = quoted(urls[0])
            switch bundleID {
            case "com.apple.Safari":
                lines += index == 0 ? ["set isEmpty to false",
                                       "try", "if (count of windows) is 1 and (count of tabs of window 1) is 1 then",
                                       "set isEmpty to URL of tab 1 of window 1 is missing value or URL of tab 1 of window 1 is \"\" or URL of tab 1 of window 1 starts with \"favorites:\"",
                                       "end if", "end try",
                                       "if isEmpty then", "set URL of document 1 to \(first)", "else", "make new document with properties {URL:\(first)}", "end if"]
                    : ["make new document with properties {URL:\(first)}"]
                lines += urls.dropFirst().map { "tell window 1 to make new tab with properties {URL:\(quoted($0))}" }
            case "company.thebrowser.Browser":
                if index == 0 { lines.append("if (count of windows) is 0 then make new window") }
                lines += urls.map { "tell front window to make new tab with properties {URL:\(quoted($0))}" }
            default:
                lines += index == 0 ? ["set isEmpty to false",
                                       "try", "if (count of windows) is 1 and (count of tabs of window 1) is 1 then",
                                       "set u to URL of tab 1 of window 1",
                                       // A page of the web can have the word in its address.
                                       "set isEmpty to (u contains \"newtab\" and u does not start with \"http\") or u is in {\"\", \"about:blank\", \"chrome://startpage/\", \"chrome://new-tab-page/\"}",
                                       "end if", "end try",
                                       "if isEmpty then", "set w to window 1", "else", "set w to make new window", "end if"]
                    : ["set w to make new window"]
                lines.append("set URL of active tab of w to \(first)")
                lines += urls.dropFirst().map { "tell w to make new tab at end of tabs with properties {URL:\(quoted($0))}" }
                if urls.count > 1 { lines.append("set active tab index of w to 1") }
            }
        }
        return (lines + ["end tell"]).joined(separator: "\n")
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .components(separatedBy: .controlCharacters).joined() + "\""
    }
}

extension SavedWindowPlacement: Hashable, @unchecked Sendable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(bundleID)
        hasher.combine(title)
        hasher.combine(identifier)
        hasher.combine(displayID)
    }
}

/// 9.4 (Save What's Open): which open window is which saved one. By its name,
/// as in a saved layout; one whose name has changed by the part of the name
/// that stays, then by its app's window order, and that is said.
public struct SceneWindowPlan: Equatable {
    public struct Match: Equatable {
        public var saved: Int
        public var candidate: Int
        public var isByOrder: Bool
    }

    public var matches: [Match] = []
    /// No window is left for these.
    public var missing: [Int] = []

    public static func make(_ saved: [SavedWindowPlacement], candidates: [SavedWindowPlacement]) -> SceneWindowPlan {
        var plan = SceneWindowPlan()
        var taken = Set<Int>(), found = Set<Int>()
        func take(_ index: Int, _ candidate: Int, byOrder: Bool = false) {
            plan.matches.append(Match(saved: index, candidate: candidate, isByOrder: byOrder))
            taken.insert(candidate)
            found.insert(index)
        }
        for (index, window) in saved.enumerated() {
            if let match = SavedWindowPlacement.uniqueMatch(window, in: candidates), !taken.contains(match) { take(index, match) }
        }
        for (index, window) in saved.enumerated() where !found.contains(index) {
            let name = stem(window.title)
            let alike = candidates.indices.filter { !taken.contains($0) && candidates[$0].bundleID == window.bundleID && stem(candidates[$0].title) == name }
            let same = saved.indices.filter { !found.contains($0) && saved[$0].bundleID == window.bundleID && stem(saved[$0].title) == name }
            if !name.isEmpty, alike.count == 1, same.count == 1 { take(index, alike[0]) }
        }
        for (index, window) in saved.enumerated() where !found.contains(index) {
            if let next = candidates.indices.first(where: { !taken.contains($0) && candidates[$0].bundleID == window.bundleID }) {
                take(index, next, byOrder: true)
            }
        }
        plan.missing = saved.indices.filter { !found.contains($0) }
        return plan
    }

    /// "my-app — -zsh — 80×24" is "my-app": what comes after the first dash
    /// changes with what runs in it or with its size.
    static func stem(_ title: String) -> String {
        for dash in [" — ", " – ", " - "] {
            if let range = title.range(of: dash) { return String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces) }
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// Where it goes on the display it was on; nil when that isn't connected.
    public static func frame(of window: SavedWindowPlacement, displayIDs: [String], visibleFrames: [CGRect]) -> CGRect? {
        var one = window
        one.title = "w"; one.identifier = ""
        return SavedWindowRestorePlan.make([one], candidates: [one], displayIDs: displayIDs, visibleFrames: visibleFrames).moves.first?.frame
    }
}
