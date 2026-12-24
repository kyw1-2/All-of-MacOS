import CryptoKit
import Foundation

/// 9.4 (B1): what AOM's items in Finder's right-click menu are, and how the
/// Finder extension asks AOM to do them. AOM writes the plan to a file; the
/// extension, in its sandbox, may read that folder and nothing else of yours.
/// Built into both, so it needs nothing but Foundation.
///
/// `aom://` links can come from any page or app. So each request carries a seal
/// made with a key that only AOM and its extension can read; one without it, an
/// old one and one seen before are refused.
public struct FinderMenuPlan: Codable, Equatable, Sendable {
    public enum Item: String, Codable, CaseIterable, Sendable {
        case newFile, copyPath, terminal, copyTo, moveTo, compress, annotate

        public var title: String {
            switch self {
            case .newFile: "New File"
            case .copyPath: "Copy Path"
            case .terminal: "Open in Terminal"
            case .copyTo: "Copy to"
            case .moveTo: "Move to"
            case .compress: "Compress to ZIP"
            case .annotate: "Annotate"
            }
        }

        public var symbol: String {
            switch self {
            case .newFile: "doc.badge.plus"
            case .copyPath: "link"
            case .terminal: "terminal"
            case .copyTo: "doc.on.doc"
            case .moveTo: "folder"
            case .compress: "doc.zipper"
            case .annotate: "pencil.tip.crop.circle"
            }
        }
    }

    public var isOn = false
    public var items: [Item] = Item.allCases
    /// Of the files New File makes: "txt", "md".
    public var fileTypes = ["txt", "md"]
    public var terminalName = "Terminal"
    /// For Copy to and Move to.
    public var folders: [String] = []
    public static let mostFolders = 8

    public init() {}

    /// A plan from another version of AOM keeps what this one knows.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try box.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        items = (try box.decodeIfPresent([String].self, forKey: .items) ?? []).compactMap(Item.init(rawValue:))
        fileTypes = try box.decodeIfPresent([String].self, forKey: .fileTypes) ?? ["txt", "md"]
        terminalName = try box.decodeIfPresent(String.self, forKey: .terminalName) ?? "Terminal"
        folders = try box.decodeIfPresent([String].self, forKey: .folders) ?? []
    }

    // MARK: Where it is

    /// Under the person's own home, also from inside the sandbox, whose home is
    /// another one.
    public static let folder: URL = {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Application Support/AllOfMacOS/FinderMenu", isDirectory: true)
    }()

    static func planFile(_ folder: URL) -> URL { folder.appendingPathComponent("plan.json") }
    static func keyFile(_ folder: URL) -> URL { folder.appendingPathComponent("key") }

    public static func read(_ folder: URL = Self.folder) -> FinderMenuPlan? {
        (try? Data(contentsOf: planFile(folder))).flatMap { try? JSONDecoder().decode(FinderMenuPlan.self, from: $0) }
    }

    /// AOM's side. The folder and the key are the owner's alone.
    public func write(to folder: URL = Self.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if (try? Data(contentsOf: Self.keyFile(folder)))?.count != 32 {
            let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            try? FileManager.default.removeItem(at: Self.keyFile(folder))
            guard FileManager.default.createFile(atPath: Self.keyFile(folder).path, contents: key, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        try JSONEncoder().encode(self).write(to: Self.planFile(folder), options: .atomic)
    }

    public static func key(_ folder: URL = Self.folder) -> Data? {
        (try? Data(contentsOf: keyFile(folder))).flatMap { $0.count == 32 ? $0 : nil }
    }

    // MARK: What the menu shows

    /// Where the right-click was.
    public struct Place: Equatable, Sendable {
        /// The chosen files; none in the empty part of a folder.
        public var files: [URL]
        /// The folder that is open there.
        public var folder: URL?
        public init(files: [URL], folder: URL?) { (self.files, self.folder) = (files, folder) }
    }

    /// Kinds of picture the annotation editor opens.
    public static let pictures: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "aomannotation"]

    /// Those that make sense there, in the person's order. Pure.
    public func shown(at place: Place) -> [Item] {
        guard isOn else { return [] }
        return items.filter { item in
            switch item {
            case .newFile: !fileTypes.isEmpty && place.folder != nil
            case .copyPath, .terminal: place.folder != nil || !place.files.isEmpty
            case .copyTo, .moveTo: !place.files.isEmpty && !folders.isEmpty
            case .compress: !place.files.isEmpty
            case .annotate: !place.files.isEmpty && place.files.allSatisfy { Self.pictures.contains($0.pathExtension.lowercased()) }
            }
        }
    }
}

/// One choice in the menu, on its way to AOM.
public struct FinderMenuRequest: Equatable, Sendable {
    public var item: FinderMenuPlan.Item
    public var files: [String]
    public var folder: String?
    /// New File's type, or the folder a copy goes to.
    public var choice: String?

    public init(item: FinderMenuPlan.Item, files: [String], folder: String?, choice: String?) {
        (self.item, self.files, self.folder, self.choice) = (item, files, folder, choice)
    }

    public static let lifetime: TimeInterval = 30
    /// Links have a length macOS still passes on; more files than this don't fit.
    public static let mostFiles = 2_000

    private struct Letter: Codable {
        var item: String
        var files: [String]
        var folder: String?
        var choice: String?
        var time: Double
        var number: String
    }

    public func link(key: Data, now: Date = Date(), number: String = UUID().uuidString) -> URL? {
        guard files.count <= Self.mostFiles,
              let letter = try? JSONEncoder().encode(Letter(item: item.rawValue, files: files, folder: folder, choice: choice,
                                                            time: now.timeIntervalSince1970, number: number)) else { return nil }
        var parts = URLComponents()
        parts.scheme = "aom"
        parts.host = "finder"
        parts.queryItems = [URLQueryItem(name: "ask", value: Self.text(letter)), URLQueryItem(name: "seal", value: Self.text(Self.seal(letter, key)))]
        return parts.url
    }

    public static func isOne(_ url: URL) -> Bool { url.scheme?.lowercased() == "aom" && url.host?.lowercased() == "finder" }

    /// The request, with the number it may be used once under. Nil when the seal
    /// isn't AOM's, or it is older than half a minute.
    public static func open(_ url: URL, key: Data, now: Date = Date()) -> (request: FinderMenuRequest, number: String)? {
        guard isOne(url), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let letter = items.first(where: { $0.name == "ask" })?.value.flatMap(data),
              let seal = items.first(where: { $0.name == "seal" })?.value.flatMap(data),
              HMAC<SHA256>.isValidAuthenticationCode(seal, authenticating: letter, using: SymmetricKey(data: key)),
              let read = try? JSONDecoder().decode(Letter.self, from: letter), let item = FinderMenuPlan.Item(rawValue: read.item),
              abs(now.timeIntervalSince1970 - read.time) <= lifetime,
              ([read.folder].compactMap { $0 } + read.files).allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }) else { return nil }
        return (FinderMenuRequest(item: item, files: read.files, folder: read.folder, choice: read.choice), read.number)
    }

    private static func seal(_ letter: Data, _ key: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: letter, using: SymmetricKey(data: key))) }

    private static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func data(_ text: String) -> Data? {
        let usual = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: usual + String(repeating: "=", count: (4 - usual.count % 4) % 4))
    }
}
