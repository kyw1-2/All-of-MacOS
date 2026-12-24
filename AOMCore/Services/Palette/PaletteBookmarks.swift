import AppKit
import Foundation

/// A browser AOM reads bookmarks from.
public struct PaletteBrowser: Equatable, Hashable {
    public let name: String
    public let bundleID: String
    /// The Chromium user-data folder under ~/Library/Application Support;
    /// nil for Safari.
    public let dataDirectory: String?

    public var isChromium: Bool { dataDirectory != nil }

    public static let safari = PaletteBrowser(name: "Safari", bundleID: "com.apple.Safari", dataDirectory: nil)
    /// Browsers that keep Chrome's `Bookmarks` JSON in each profile folder.
    public static let chromiumFamily: [PaletteBrowser] = [
        PaletteBrowser(name: "Google Chrome", bundleID: "com.google.Chrome", dataDirectory: "Google/Chrome"),
        PaletteBrowser(name: "Google Chrome Beta", bundleID: "com.google.Chrome.beta", dataDirectory: "Google/Chrome Beta"),
        PaletteBrowser(name: "Google Chrome Canary", bundleID: "com.google.Chrome.canary", dataDirectory: "Google/Chrome Canary"),
        PaletteBrowser(name: "Naver Whale", bundleID: "com.naver.Whale", dataDirectory: "Naver/Whale"),
        PaletteBrowser(name: "Brave", bundleID: "com.brave.Browser", dataDirectory: "BraveSoftware/Brave-Browser"),
        PaletteBrowser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", dataDirectory: "Microsoft Edge"),
        PaletteBrowser(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", dataDirectory: "Vivaldi"),
        PaletteBrowser(name: "Arc", bundleID: "company.thebrowser.Browser", dataDirectory: "Arc/User Data"),
        PaletteBrowser(name: "Chromium", bundleID: "org.chromium.Chromium", dataDirectory: "Chromium"),
    ]
}

public struct PaletteBookmark: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let url: URL
    /// Folders from the root: ["Bookmarks bar", "Dev"].
    public let folder: [String]
    public let browser: PaletteBrowser
    /// Chrome's profile folder ("Default", "Profile 1"), nil for Safari.
    public let profileDirectory: String?
    /// The profile's display name ("Work"), when Chrome has more than one.
    public let profileName: String?
    /// "Bookmarks bar › Dev" and the page's host, made once: each letter typed
    /// looks at every bookmark.
    public let folderPath: String
    let host: String

    public init(id: String, title: String, url: URL, folder: [String], browser: PaletteBrowser,
                profileDirectory: String?, profileName: String?) {
        self.init(id: id, title: title, url: url, folder: Folder(folder), browser: browser,
                  profileDirectory: profileDirectory, profileName: profileName)
    }

    /// A folder and its path in words, made once for all its bookmarks (9.3.1).
    struct Folder {
        let names: [String]
        let path: String

        init(_ names: [String] = []) {
            self.names = names
            path = names.joined(separator: " › ")
        }

        func inside(_ name: String) -> Folder { name.isEmpty ? self : Folder(names + [name]) }
    }

    init(id: String, title: String, url: URL, folder: Folder, browser: PaletteBrowser,
         profileDirectory: String?, profileName: String?) {
        self.id = id; self.title = title; self.url = url; self.folder = folder.names; self.browser = browser
        self.profileDirectory = profileDirectory; self.profileName = profileName
        folderPath = folder.path
        host = url.host ?? ""
    }
}

public enum PaletteBookmarkError: Error, Equatable {
    case notBookmarks
    /// Reading Safari's file needs Full Disk Access.
    case permissionDenied
}

public enum PaletteBookmarkParser {
    /// Only web pages: bookmarklets (javascript:) and local or browser
    /// pages are left out, so choosing a result never runs a script.
    public static func isOpenable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && !(url.host ?? "").isEmpty
    }

    /// Chrome's `Bookmarks` JSON: roots bookmark_bar, other and synced, each a
    /// tree of `{"type": "folder", "children": […]}` and `{"type": "url"}`.
    /// Signed-in profiles of current Chrome keep the same format in
    /// `AccountBookmarks`; `file` keeps the two apart in the ids.
    public static func chrome(_ data: Data, browser: PaletteBrowser, profileDirectory: String,
                       profileName: String?, file: String = "Bookmarks") throws -> [PaletteBookmark] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = root["roots"] as? [String: Any] else { throw PaletteBookmarkError.notBookmarks }
        var result: [PaletteBookmark] = []
        let fallbackNames = ["bookmark_bar": "Bookmarks bar", "other": "Other bookmarks", "synced": "Mobile bookmarks"]
        func walk(_ node: [String: Any], folder: PaletteBookmark.Folder) {
            guard result.count < 20_000 else { return }
            let type = node["type"] as? String
            if type == "url" {
                guard let raw = node["url"] as? String, let url = URL(string: raw), isOpenable(url) else { return }
                let name = (node["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? raw
                let key = node["guid"] as? String ?? node["id"] as? String ?? "\(result.count)"
                let scope = file == "Bookmarks" ? profileDirectory : "\(profileDirectory)|\(file)"
                result.append(PaletteBookmark(id: "\(browser.bundleID)|\(scope)|\(key)", title: name, url: url,
                                              folder: folder, browser: browser, profileDirectory: profileDirectory,
                                              profileName: profileName))
            } else if let children = node["children"] as? [[String: Any]] {
                let inner = folder.inside(node["name"] as? String ?? "")
                for child in children { walk(child, folder: inner) }
            }
        }
        for key in ["bookmark_bar", "other", "synced"] {
            guard var node = roots[key] as? [String: Any] else { continue }
            if (node["name"] as? String ?? "").isEmpty { node["name"] = fallbackNames[key] }
            walk(node, folder: .init())
        }
        return result
    }

    /// Safari's Bookmarks.plist: WebBookmarkTypeList folders (BookmarksBar is
    /// Favorites), WebBookmarkTypeLeaf pages, and the Reading List.
    public static func safari(_ data: Data) throws -> [PaletteBookmark] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["WebBookmarkType"] != nil || root["Children"] != nil else { throw PaletteBookmarkError.notBookmarks }
        var result: [PaletteBookmark] = []
        let folderNames = ["BookmarksBar": "Favorites", "BookmarksMenu": "Bookmarks Menu", "com.apple.ReadingList": "Reading List"]
        func walk(_ node: [String: Any], folder: PaletteBookmark.Folder) {
            guard result.count < 20_000 else { return }
            switch node["WebBookmarkType"] as? String {
            case "WebBookmarkTypeLeaf":
                guard let raw = node["URLString"] as? String, let url = URL(string: raw), isOpenable(url) else { return }
                let title = ((node["URIDictionary"] as? [String: Any])?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? url.host ?? raw
                let key = node["WebBookmarkUUID"] as? String ?? "\(result.count)"
                result.append(PaletteBookmark(id: "\(PaletteBrowser.safari.bundleID)|\(key)", title: title, url: url,
                                              folder: folder, browser: .safari, profileDirectory: nil, profileName: nil))
            case "WebBookmarkTypeProxy":
                return // History
            default:
                let title = node["Title"] as? String ?? ""
                let inner = folder.inside(folderNames[title] ?? title)
                for child in node["Children"] as? [[String: Any]] ?? [] { walk(child, folder: inner) }
            }
        }
        walk(root, folder: .init())
        return result
    }

    /// Profile folders that hold bookmarks, with their names from Chrome's
    /// `Local State` (`profile.info_cache.<folder>.name`). Guest and System
    /// profiles are left out.
    public static func chromeProfiles(localState: Data?, folders: [String]) -> [(directory: String, name: String?)] {
        chromeProfiles(names: localState.map(chromeProfileNames) ?? [:], folders: folders)
    }

    /// Each profile folder's name in `Local State`.
    static func chromeProfileNames(_ localState: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: localState) as? [String: Any],
              let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [:] }
        return cache.compactMapValues { info in
            (info as? [String: Any])?["name"].flatMap { $0 as? String }.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    static func chromeProfiles(names: [String: String], folders: [String]) -> [(directory: String, name: String?)] {
        folders
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { ($0, names[$0]) }
    }
}

public enum PaletteBookmarkSearch {
    /// Bookmarks matching `query`: the title first, then the host, then the
    /// folder; one result per URL and browser profile; at most `limit`.
    public static func results(_ bookmarks: [PaletteBookmark], query: String, limit: Int = 20) -> [PaletteBookmark] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let prepared = PaletteFuzzy.Query(trimmed) else { return [] }
        return PaletteFuzzy.ranked(bookmarks, matching: prepared, limit: limit,
                                   minimum: PaletteFuzzy.subsequenceFloor + 40,
                                   uniqueBy: { "\($0.url.absoluteString)|\($0.browser.bundleID)|\($0.profileDirectory ?? "")" }) { bookmark, match in
            match.consider(bookmark.title)
            match.consider(bookmark.host, penalty: 40)
            match.consider(bookmark.folderPath, penalty: 120)
        }
    }
}

/// Reads every installed browser's bookmarks off the main thread and keeps
/// each file's result until the file changes (modification date and size),
/// or until the launcher hasn't asked for a while.
public final class PaletteBookmarkLoader: @unchecked Sendable {
    public static let shared = PaletteBookmarkLoader()

    public enum SafariAccess: Equatable {
        case readable
        /// The file exists but macOS refused it: Full Disk Access is off.
        case needsFullDiskAccess
        /// No Safari bookmarks file (or Safari isn't installed).
        case missing
    }

    public struct Snapshot {
        public var bookmarks: [PaletteBookmark]
        public var safari: SafariAccess
    }

    /// A file as it was when it was read.
    private struct Stamp: Equatable {
        let modified: Date?
        let size: Int?

        init(_ file: URL) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            modified = attributes?[.modificationDate] as? Date
            size = (attributes?[.size] as? NSNumber)?.intValue
        }
    }

    private let lock = NSLock()
    private var cache: [String: (stamp: Stamp, bookmarks: [PaletteBookmark])] = [:]
    /// 9.3.1: every bookmark of every browser stayed in memory from the first
    /// search until AOM quit. After ten minutes without one they go, and the
    /// next search reads the files again in the background.
    static let keepSeconds: TimeInterval = 600
    private var looks = 0
    /// Files whose bookmarks are kept (tests).
    var keptFiles: Int { lock.withLock { cache.count } }
    /// The profiles' names in each `Local State`, a file of many megabytes
    /// that Chrome keeps for much else.
    private var profileNames: [String: (stamp: Stamp, names: [String: String])] = [:]
    /// Files larger than this are not bookmarks worth parsing.
    public static let maximumFileSize = 32 * 1024 * 1024
    /// The bookmark files of a Chromium profile.
    public static let chromeFiles = ["Bookmarks", "AccountBookmarks"]

    /// Test seams.
    public var home: URL = FileManager.default.homeDirectoryForCurrentUser
    public var isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }

    public func load() -> Snapshot {
        defer { forgetLater() }
        var all: [PaletteBookmark] = []
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        for browser in PaletteBrowser.chromiumFamily {
            guard let directory = browser.dataDirectory else { continue }
            let root = support.appendingPathComponent(directory, isDirectory: true)
            // Most of the nine have no folder here: Launch Services is asked only about the others.
            guard let folders = try? FileManager.default.contentsOfDirectory(atPath: root.path), isInstalled(browser.bundleID) else { continue }
            let profiles = PaletteBookmarkParser.chromeProfiles(names: names(in: root.appendingPathComponent("Local State")), folders: folders)
            for profile in profiles {
                let folder = root.appendingPathComponent(profile.directory, isDirectory: true)
                let name = profiles.count > 1 ? profile.name ?? profile.directory : nil
                // Local bookmarks, then the signed-in account's (Chrome 2025+).
                // EncryptedAccountBookmarks* can't be read and are left alone.
                for file in Self.chromeFiles {
                    all += cached(folder.appendingPathComponent(file)) { data in
                        try PaletteBookmarkParser.chrome(data, browser: browser, profileDirectory: profile.directory,
                                                         profileName: name, file: file)
                    } ?? []
                }
            }
        }
        var safari = SafariAccess.missing
        if isInstalled(PaletteBrowser.safari.bundleID) {
            // Read it directly: without Full Disk Access even a stat of the
            // file can fail, so "exists" can't tell missing from refused.
            let file = home.appendingPathComponent("Library/Safari/Bookmarks.plist")
            do {
                all += try cachedThrowing(file) { try PaletteBookmarkParser.safari($0) }
                safari = .readable
            } catch PaletteBookmarkError.permissionDenied {
                safari = .needsFullDiskAccess
            } catch {
                safari = .missing // no file, or not a bookmarks file
            }
        }
        return Snapshot(bookmarks: all, safari: safari)
    }

    private func forgetLater() {
        let look = lock.withLock { looks += 1; return looks }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.keepSeconds) { [weak self] in
            self?.forget(after: look)
        }
    }

    /// Lets the bookmarks go unless they were asked for again after `look`.
    /// The profiles' names stay: a few words from a file of many megabytes.
    func forget(after look: Int) {
        lock.lock()
        defer { lock.unlock() }
        if look == looks { cache.removeAll() }
    }

    private func names(in localState: URL) -> [String: String] {
        let stamp = Stamp(localState)
        lock.lock()
        let known = profileNames[localState.path]
        lock.unlock()
        if let known, known.stamp == stamp { return known.names }
        guard let data = try? BoundedFileData.read(from: localState, maximumBytes: Self.maximumFileSize) else { return [:] }
        let names = PaletteBookmarkParser.chromeProfileNames(data)
        lock.lock()
        profileNames[localState.path] = (stamp, names)
        lock.unlock()
        return names
    }

    private func cached(_ file: URL, parse: (Data) throws -> [PaletteBookmark]) -> [PaletteBookmark]? {
        try? cachedThrowing(file, parse: parse)
    }

    private func cachedThrowing(_ file: URL, parse: (Data) throws -> [PaletteBookmark]) throws -> [PaletteBookmark] {
        let stamp = Stamp(file)
        lock.lock()
        if let entry = cache[file.path], entry.stamp == stamp {
            lock.unlock()
            return entry.bookmarks
        }
        lock.unlock()
        if let size = stamp.size, size > Self.maximumFileSize { return [] }
        let data: Data
        do {
            data = try BoundedFileData.read(from: file, maximumBytes: Self.maximumFileSize)
        } catch BoundedFileData.Failure.tooLarge {
            return []
        } catch let error as CocoaError where error.code == .fileReadNoPermission || error.code == .fileWriteNoPermission {
            // FileHandle(forReadingFrom:) on macOS reports a denied open as
            // Cocoa error 513 (fileWriteNoPermission), unlike Data(contentsOf:)
            // which reports 257 (fileReadNoPermission). Treat both as denied.
            throw PaletteBookmarkError.permissionDenied
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain &&
            (error.code == Int(EACCES) || error.code == Int(EPERM)) {
            // FileHandle(forReadingFrom:) reports POSIX EACCES for chmod(0)
            // and certain Safari privacy denials; Data(contentsOf:) formerly
            // normalized these to Cocoa's fileReadNoPermission.
            throw PaletteBookmarkError.permissionDenied
        }
        let bookmarks = try parse(data)
        lock.lock()
        cache[file.path] = (stamp, bookmarks)
        lock.unlock()
        return bookmarks
    }
}

public enum PaletteBookmarkOpener {
    /// System Settings › Privacy & Security › Full Disk Access.
    public static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Opens the bookmark in the browser it came from; a Chrome bookmark in
    /// its own profile (`--profile-directory`, handed to the running Chrome).
    @MainActor
    public static func open(_ bookmark: PaletteBookmark, completion: @escaping (Error?) -> Void = { _ in }) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bookmark.browser.bundleID) else {
            NSWorkspace.shared.open(bookmark.url)
            completion(nil)
            return
        }
        BrowserProfileLauncher.open(bookmark.url, app: app, bundleID: bookmark.browser.bundleID,
                                    profile: bookmark.profileName == nil ? nil : bookmark.profileDirectory,
                                    completion: completion)
    }
}
