import AOMCore
import AppKit
import Foundation

/// 7.2.2: DeepSeek Harness as a launcher agent beside Claude Code and Codex.
///
/// The desktop app (com.deepseek.dsh-desktop) ships the `dsh` runtime inside
/// its app.asar but no command on the PATH. Its launcher has a headless
/// profile — `dsh --profile headless --json "task"` answers one task with
/// newline-delimited events (session, tool_call, text, final) and
/// `--session-id` continues it — and the app's Electron binary runs Node
/// with ELECTRON_RUN_AS_NODE. Node can't import ES modules from inside an
/// asar archive (every plugin failed to load), so the runtime is copied out
/// once per app version to ~/Library/Caches/AllOfMacOS/DeepSeekHarness/<version>
/// (about 107 MB, 9,800 files). It runs read-only (DSH_PERMISSION_MODE) in
/// the home folder, with the user's own DeepSeek Harness sign-in (~/.dsh).
enum AOMDeepSeekHarness {
    static let bundleID = "com.deepseek.dsh"

    static var appURL: URL? {
        let fallback = URL(fileURLWithPath: "/Applications/DeepSeek Harness.app")
        if FileManager.default.fileExists(atPath: fallback.path) { return fallback }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.deepseek.dsh-desktop")
    }

    static var isInstalled: Bool { executable != nil }

    /// Newer releases ship a standalone CLI; older releases need Electron's Node mode.
    static var bundledCLI: URL? {
        guard let app = appURL else { return nil }
        let cli = app.appendingPathComponent("Contents/Resources/runtime/cli/bin/dsh")
        return FileManager.default.isExecutableFile(atPath: cli.path) ? cli : nil
    }

    static var executable: URL? {
        if let cli = bundledCLI { return cli }
        guard let app = appURL else { return nil }
        let binary = app.appendingPathComponent("Contents/MacOS/DeepSeek Harness")
        return FileManager.default.isExecutableFile(atPath: binary.path) ? binary : nil
    }

    static var version: String {
        appURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "unknown"
    }

    static var cacheRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/AllOfMacOS/DeepSeekHarness", isDirectory: true)
    }

    static func runtimeFolder(version: String = version) -> URL { cacheRoot.appendingPathComponent(version, isDirectory: true) }

    /// The launcher script inside the copied runtime.
    static func binScript(in runtime: URL) -> URL {
        runtime.appendingPathComponent("dsh/node_modules/@deepseek-ai/dsh/lib/bin.js")
    }

    static func proxyPatch(in runtime: URL) -> URL {
        runtime.appendingPathComponent("aom-local-proxy.patch.yml")
    }

    /// Use the user's loopback OpenAI-compatible proxy without sending its key to a remote host.
    static func proxyBaseURL(_ environment: [String: String]) -> String {
        for name in ["AOM_DSH_PROXY_BASE_URL", "DEEPSEEK_BASE_URL"] {
            guard let value = environment[name], let url = URLComponents(string: value),
                  url.scheme == "http", ["127.0.0.1", "localhost", "::1"].contains(url.host ?? ""),
                  url.path == "/v1", url.user == nil, url.password == nil,
                  url.query == nil, url.fragment == nil else { continue }
            return value
        }
        return "http://127.0.0.1:11435/v1"
    }

    static func proxyPatchText(baseURL: String) -> String {
        """
        - id: llm-pi-ai
          config:
            providers:
              aom-local-proxy:
                apiKeyEnv: AOM_DSH_PROXY_KEY
                api: openai-completions
                baseURL: \(baseURL)
                compat:
                  supportsDeveloperRole: false
                  maxTokensField: max_tokens
                models:
                  - id: deepseek-flash
        - id: agent-default-model
          config:
            provider: aom-local-proxy
            model: deepseek-flash
        """
    }

    /// Pure: the arguments of one read-only headless turn.
    static func arguments(script: URL, prompt: String, session: String?) -> [String] {
        var args = [script.path, "--profile", "headless", "--json"]
        if let session { args += ["--session-id", session] }
        return args + ["--", prompt]
    }

    static func arguments(prompt: String, session: String?) -> [String] {
        guard bundledCLI != nil else {
            return arguments(script: binScript(in: runtimeFolder()), prompt: prompt, session: session)
        }
        var args = ["--profile", "headless", "--patch", proxyPatch(in: runtimeFolder()).path,
                    "--json", "--permission-mode", "read-only"]
        if let session { args += ["--session-id", session] }
        return args + ["--", prompt]
    }

    /// Pure: the agent's environment — Node mode, the read-only sandbox.
    static func environment(_ base: [String: String]) -> [String: String] {
        var environment = base
        if bundledCLI != nil {
            environment.removeValue(forKey: "ELECTRON_RUN_AS_NODE")
            environment["AOM_DSH_PROXY_KEY"] = "local-proxy"
        } else {
            environment["ELECTRON_RUN_AS_NODE"] = "1"
        }
        environment["DSH_PERMISSION_MODE"] = "read-only"
        return environment
    }

    // MARK: The copied runtime

    private static let lock = NSLock()

    /// Copies the runtime out of the app once per version (a few seconds),
    /// then answers at once; older versions' copies are removed.
    static func prepareRuntime() throws -> URL {
        lock.lock(); defer { lock.unlock() }
        guard let app = appURL else { throw AOMAIError(message: "DeepSeek Harness isn't installed (looked for \(bundleID)).") }
        let folder = runtimeFolder()
        let marker = folder.appendingPathComponent(".complete")
        if bundledCLI != nil {
            guard AOMCodeSignature.isStillValid(app) else {
                throw AOMAIError(message: "DeepSeek Harness's signature isn't valid; reinstall it.")
            }
            let patch = proxyPatchText(baseURL: proxyBaseURL(ProcessInfo.processInfo.environment))
            // 9.2: ready since the last question, as it mostly is.
            if FileManager.default.fileExists(atPath: marker.path),
               (try? String(contentsOf: proxyPatch(in: folder), encoding: .utf8)) == patch { return folder }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try patch.write(to: proxyPatch(in: folder), atomically: true, encoding: .utf8)
            try Data().write(to: marker)
            // 7.30: the Electron runtime earlier releases needed (134 MB here
            // for 0.1.0-rc.22) is no longer read once the app has its own CLI.
            pruneVersions(in: cacheRoot, keeping: folder.lastPathComponent)
            return folder
        }
        if FileManager.default.fileExists(atPath: marker.path) { return folder }
        // 7.27: code is copied out of a signed, unmodified app only.
        guard AOMCodeSignature.isValid(app) else {
            throw AOMAIError(message: "DeepSeek Harness's signature isn't valid; reinstall it.")
        }
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let resources = app.appendingPathComponent("Contents/Resources")
        try extract(asar: resources.appendingPathComponent("app.asar"), unpacked: resources.appendingPathComponent("app.asar.unpacked"),
                    subtree: "dsh", into: folder)
        try Data().write(to: marker)
        pruneVersions(in: cacheRoot, keeping: folder.lastPathComponent)
        return folder
    }

    /// Removes the runtime folders of other Harness versions from AOM's own cache.
    static func pruneVersions(in root: URL, keeping current: String) {
        for old in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != current {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// Writes one subtree of an Electron asar archive (header: a pickled
    /// JSON index; file offsets after it), with its unpacked native files.
    static func extract(asar: URL, unpacked: URL, subtree: String, into destination: URL) throws {
        let handle = try FileHandle(forReadingFrom: asar)
        defer { try? handle.close() }
        guard let prefix = try handle.read(upToCount: 16), prefix.count == 16 else { throw AOMAIError(message: "The DeepSeek Harness archive is unreadable.") }
        func word(_ offset: Int) -> Int { Int(prefix[offset..<offset + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian) }
        let headerSize = word(4), jsonSize = word(12)
        // 7.27: limits on what the archive may claim, so a damaged or swapped
        // app.asar cannot exhaust memory or disk.
        guard jsonSize > 0, jsonSize <= extractLimits.indexBytes, headerSize >= jsonSize else {
            throw AOMAIError(message: "The DeepSeek Harness archive is unreadable.")
        }
        guard let json = try handle.read(upToCount: jsonSize), json.count == jsonSize,
              let index = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let files = index["files"] as? [String: Any], let root = files[subtree] as? [String: Any] else {
            throw AOMAIError(message: "DeepSeek Harness's archive has no \(subtree) runtime.")
        }
        let base = UInt64(8 + headerSize)
        let fm = FileManager.default
        let extractedRoot = destination.appendingPathComponent(subtree).standardizedFileURL.path
        var written = 0
        func walk(_ node: [String: Any], _ relative: String, depth level: Int = 0) throws {
            guard level <= extractLimits.depth else { throw AOMAIError(message: "The DeepSeek Harness archive nests too deeply.") }
            guard let children = node["files"] as? [String: Any] else { return }
            for (name, value) in children {
                guard let entry = value as? [String: Any], !name.contains("/"), name != "..", name != "." else { continue }
                let path = relative.isEmpty ? name : relative + "/" + name
                let target = destination.appendingPathComponent(subtree + "/" + path)
                // 7.27: nothing is written through a link made earlier.
                // 7.27.1: anywhere on the way, not only the last folder — the
                // parent's real path must still be inside the extracted tree.
                guard !AOMPathPolicy.isSymlink(target.deletingLastPathComponent()),
                      AOMPathPolicy.resolvesInside(target.deletingLastPathComponent().path, root: extractedRoot) else { continue }
                if entry["files"] != nil {
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                    try walk(entry, path, depth: level + 1)
                } else if let link = entry["link"] as? String {
                    // asar links are relative to the archive's root. 7.27: the
                    // link must resolve inside the extracted subtree (a "../.."
                    // or absolute link pointed anywhere).
                    let depth = (subtree + "/" + path).split(separator: "/").count - 1
                    let destinationPath = String(repeating: "../", count: depth) + link
                    let resolved = target.deletingLastPathComponent().appendingPathComponent(destinationPath).standardizedFileURL.path
                    guard !link.hasPrefix("/"), resolved == extractedRoot || resolved.hasPrefix(extractedRoot + "/") else { continue }
                    try? fm.createSymbolicLink(atPath: target.path, withDestinationPath: destinationPath)
                } else if entry["unpacked"] as? Bool == true {
                    let source = unpacked.appendingPathComponent(subtree + "/" + path)
                    // 7.27.1: unpacked files count toward the same limits, and
                    // only a regular file is copied (not a link or a folder).
                    var info = stat()
                    guard lstat(source.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
                    let size = Int(info.st_size)
                    written += size
                    guard (0...extractLimits.fileBytes).contains(size), written <= extractLimits.totalBytes else {
                        throw AOMAIError(message: "The DeepSeek Harness archive is larger than expected.")
                    }
                    try? fm.removeItem(at: target)
                    try fm.copyItem(at: source, to: target)
                } else {
                    let size = (entry["size"] as? Int) ?? 0
                    let offset = UInt64((entry["offset"] as? String).flatMap { UInt64($0) } ?? 0)
                    written += max(0, size)
                    guard (0...extractLimits.fileBytes).contains(size), written <= extractLimits.totalBytes else {
                        throw AOMAIError(message: "The DeepSeek Harness archive is larger than expected.")
                    }
                    let (start, overflow) = base.addingReportingOverflow(offset)
                    guard !overflow else { throw AOMAIError(message: "The DeepSeek Harness archive is unreadable.") }
                    try handle.seek(toOffset: start)
                    let data = size > 0 ? (try handle.read(upToCount: size) ?? Data()) : Data()
                    try data.write(to: target)
                    if entry["executable"] as? Bool == true {
                        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
                    }
                }
            }
        }
        try fm.createDirectory(at: destination.appendingPathComponent(subtree), withIntermediateDirectories: true)
        try walk(root, "")
    }

    static let extractLimits = (indexBytes: 32 << 20, fileBytes: 100 << 20, totalBytes: 512 << 20, depth: 32)

    /// ⌘J: the conversation goes on in the DeepSeek Harness app.
    @discardableResult
    static func openApp() -> Bool {
        guard let app = appURL else { return false }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
