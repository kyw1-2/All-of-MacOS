import Foundation

/// 9.5: which apps have a newer version, told by the same place each app asks
/// itself: its Sparkle feed, its Electron update file, or the App Store. Pure
/// but for reading an app's own files.
public enum AppUpdates {
    public enum Source: Equatable, Sendable {
        case sparkle(URL)
        case electron(URL)
        case store

        public var title: String {
            switch self {
            case .sparkle, .electron: "The app itself"
            case .store: "App Store"
            }
        }
    }

    public struct App: Equatable, Identifiable, Sendable {
        public let url: URL
        public let bundleID: String
        public let name: String
        /// "4.2", and the number the maker counts builds by.
        public let version: String
        public let build: String
        /// Nil: it doesn't tell where its updates are.
        public let source: Source?
        public var id: String { url.path }

        public init(url: URL, bundleID: String, name: String, version: String, build: String, source: Source?) {
            (self.url, self.bundleID, self.name, self.version, self.build, self.source) = (url, bundleID, name, version, build, source)
        }
    }

    public struct Latest: Equatable, Sendable {
        public var version: String
        public var build: String?
        /// Its page in the App Store.
        public var page: URL?
        public init(version: String, build: String? = nil, page: URL? = nil) { (self.version, self.build, self.page) = (version, build, page) }
    }

    // MARK: The apps

    public static let folders: [URL] = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Applications/Utilities"),
                                        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]

    public static func installed(in folders: [URL] = AppUpdates.folders) -> [App] {
        folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
            .filter { $0.pathExtension == "app" }.compactMap(app)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func app(at url: URL) -> App? {
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")), let id = info["CFBundleIdentifier"] as? String,
              let version = info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String else { return nil }
        // macOS brings its own along.
        guard !id.hasPrefix("com.apple.") || isFromStore(url) else { return nil }
        return App(url: url, bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                   version: version, build: info["CFBundleVersion"] as? String ?? version, source: source(of: url, info: info, id: id))
    }

    static func isFromStore(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) }

    static func source(of url: URL, info: NSDictionary, id: String) -> Source? {
        if isFromStore(url) { return .store }
        let feed = UserDefaults(suiteName: id)?.string(forKey: "SUFeedURL") ?? info["SUFeedURL"] as? String
        if let feed = feed.flatMap(URL.init(string:)), feed.scheme == "https" { return .sparkle(feed) }
        guard let text = try? String(contentsOf: url.appendingPathComponent("Contents/Resources/app-update.yml"), encoding: .utf8) else { return nil }
        return electronFile(text).map(Source.electron)
    }

    /// Where Electron's updater looks, from the file it has with it.
    static func electronFile(_ text: String) -> URL? {
        let values = plainYAML(text), file = (values["channel"] ?? "latest") + "-mac.yml"
        switch values["provider"] {
        case "generic":
            guard let base = values["url"].flatMap(URL.init(string:)), base.scheme == "https" else { return nil }
            return base.appendingPathComponent(file)
        case "github":
            guard let owner = values["owner"], let repo = values["repo"], values["private"] != "true" else { return nil }
            return URL(string: "https://github.com/\(owner)/\(repo)/releases/latest/download/\(file)")
        default: return nil
        }
    }

    /// "key: value" lines that aren't inside anything.
    static func plainYAML(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) where line.first != " " && line.first != "-" && line.first != "#" {
            guard let colon = line.firstIndex(of: ":") else { continue }
            values[line[..<colon].trimmingCharacters(in: .whitespaces)] = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
        }
        return values
    }

    // MARK: What the makers say

    public static func electron(_ data: Data) -> Latest? {
        plainYAML(String(decoding: data, as: UTF8.self))["version"].flatMap { $0.isEmpty ? nil : Latest(version: $0) }
    }

    /// The newest item of a feed that this macOS can run, and that isn't for testers.
    public static func sparkle(_ data: Data, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Latest? {
        let feed = Feed()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = feed
        guard parser.parse() || !feed.items.isEmpty else { return nil }
        let own = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return feed.items.filter { item in
            item.channel.isEmpty && !item.build.isEmpty && !isNewer(item.least, than: own) && (item.system.isEmpty || item.system == "macos")
        }.max { isNewer($1.build, than: $0.build) }.map { Latest(version: $0.version.isEmpty ? $0.build : $0.version, build: $0.build) }
    }

    private final class Feed: NSObject, XMLParserDelegate {
        struct Item { var build = "", version = "", channel = "", least = "0", system = "" }
        var items: [Item] = []
        private var item: Item?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            text = ""
            if name == "item" { item = Item() }
            guard name == "enclosure" else { return }
            if let build = attributes["sparkle:version"] { item?.build = build }
            if let version = attributes["sparkle:shortVersionString"] { item?.version = version }
            if let system = attributes["sparkle:os"] { item?.system = system }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "sparkle:version": item?.build = words
            case "sparkle:shortVersionString": item?.version = words
            case "sparkle:channel": item?.channel = words
            case "sparkle:minimumSystemVersion": item?.least = words
            case "item":
                if let item { items.append(item) }
                item = nil
            default: break
            }
            text = ""
        }
    }

    /// Asks for several at once; the store answers with what it has.
    public static func storeQuestion(_ ids: [String], region: String) -> URL? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")
        parts?.queryItems = [.init(name: "bundleId", value: ids.joined(separator: ",")), .init(name: "country", value: region.lowercased()),
                             .init(name: "entity", value: "macSoftware"), .init(name: "limit", value: "200")]
        return parts?.url
    }

    public static func store(_ data: Data) -> [String: Latest] {
        struct Answer: Decodable {
            struct One: Decodable { let bundleId: String?; let version: String?; let trackId: Int?; let kind: String? }
            let results: [One]
        }
        let all = (try? JSONDecoder().decode(Answer.self, from: data))?.results ?? []
        var found: [String: Latest] = [:]
        // An app of the same name for the iPhone has versions of its own.
        for one in all where one.kind == "mac-software" {
            guard let id = one.bundleId, let version = one.version else { continue }
            found[id] = Latest(version: version, page: one.trackId.flatMap { URL(string: "macappstore://apps.apple.com/app/id\($0)") })
        }
        return found
    }

    // MARK: Newer or not

    public static func isUpdate(_ latest: Latest, for app: App) -> Bool {
        guard case .sparkle = app.source, let build = latest.build else { return isNewer(latest.version, than: app.version) }
        return isNewer(build, than: app.build)
    }

    /// Part by part: 1.10 after 1.9, 2.0 the same as 2, and 2.0 after 2.0-beta.3.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let a = parts(a), b = parts(b)
        for index in 0..<max(a.count, b.count) {
            let one = index < a.count ? a[index] : .end, other = index < b.count ? b[index] : .end
            if one.order != other.order { return one.order > other.order }
        }
        return false
    }

    private enum Part {
        case word(String), end, number(Int)

        /// A word (beta) before nothing, and nothing the same as a zero.
        var order: (Int, Int, String) {
            switch self {
            case .word(let word): (0, 0, word)
            case .end: (1, 0, "")
            case .number(let number): (1, number, "")
            }
        }
    }

    private static func parts(_ version: String) -> [Part] {
        var parts: [Part] = [], run = ""
        func close() {
            if !run.isEmpty { parts.append(Int(run).map(Part.number) ?? .word(run)) }
            run = ""
        }
        // What stands after a plus or in brackets is no version.
        for character in version.lowercased().prefix(while: { $0 != "+" && $0 != "(" }) {
            guard character.isASCII, character.isLetter || character.isNumber else { close(); continue }
            if let last = run.last, last.isNumber != character.isNumber { close() }
            run.append(character)
        }
        close()
        if case .word("v")? = parts.first { parts.removeFirst() }
        return parts
    }
}
