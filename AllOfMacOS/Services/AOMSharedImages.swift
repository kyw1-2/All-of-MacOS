import Foundation

struct AOMSharedImages: Equatable {
    enum Mode: String { case annotate, pin }
    let mode: Mode
    let files: [URL]

    static func parse(_ url: URL) -> Self? {
        guard url.scheme?.lowercased() == "aom", url.host?.lowercased() == "share-images",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.path.isEmpty || components.path == "/" else { return nil }
        let items = components.queryItems ?? []
        guard items.allSatisfy({ $0.name == "mode" || $0.name == "file" }),
              items.filter({ $0.name == "mode" }).count == 1,
              let value = items.first(where: { $0.name == "mode" })?.value,
              let mode = Mode(rawValue: value) else { return nil }
        let paths = items.filter { $0.name == "file" }.compactMap(\.value)
        guard (1...8).contains(paths.count), items.count == paths.count + 1,
              paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }),
              paths.allSatisfy({ isStaged($0, in: stagingDirectory) }) else { return nil }
        return Self(mode: mode, files: paths.map { URL(fileURLWithPath: $0) })
    }

    /// 7.27: only files the Share extension staged. The link is public (any
    /// web page or app can open `aom://`), and any absolute path used to be
    /// opened in the editor or pinned on screen without asking.
    static var stagingDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.kyw.allofmacos.annotationshare/Data/tmp/AOMSharedImages",
                                    isDirectory: true)
    }

    /// Pure apart from the file system: a regular file (not a link), named
    /// `<UUID>.<ext>` as staging names them, directly inside `directory`
    /// once every link and `..` is resolved.
    static func isStaged(_ path: String, in directory: URL) -> Bool {
        let url = URL(fileURLWithPath: path)
        let name = url.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: name) != nil, !AOMPathPolicy.isSymlink(atPath: path) else { return false }
        let parent = AOMPathPolicy.canonicalRealPath(url.deletingLastPathComponent().path)
        guard parent == AOMPathPolicy.canonicalRealPath(directory.path) else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
