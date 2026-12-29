import AOMCore
import AppKit
import Foundation
import Security

/// 7.2.2: DeepSeek Harness as a launcher agent beside Claude Code and Codex.
///
/// The desktop app (com.deepseek.dsh-desktop) ships the `dsh` runtime inside
/// its app.asar but no command on the PATH. Its launcher has a headless
/// profile — `dsh --profile headless --json "task"` answers one task with
/// newline-delimited events (session, tool_call, text, final) and
/// `--session-id` continues it — and the app's Electron binary runs Node
/// with ELECTRON_RUN_AS_NODE. Node can't import ES modules from inside an
/// asar archive. Older releases are unpacked into a private temporary folder
/// for the turn; current releases run the CLI from the verified bundle. No
/// executable is taken from a previously writable cache. It runs read-only in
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

    static func arguments(in runtime: URL, standalone: Bool, prompt: String, session: String?) -> [String] {
        guard standalone else {
            return arguments(script: binScript(in: runtime), prompt: prompt, session: session)
        }
        var args = ["--profile", "headless", "--patch", proxyPatch(in: runtime).path,
                    "--json", "--permission-mode", "read-only"]
        if let session { args += ["--session-id", session] }
        return args + ["--", prompt]
    }

    /// Pure: the agent's environment — Node mode, the read-only sandbox.
    static func environment(_ base: [String: String], standalone: Bool) -> [String: String] {
        var environment = base
        if standalone {
            environment.removeValue(forKey: "ELECTRON_RUN_AS_NODE")
            environment["AOM_DSH_PROXY_KEY"] = "local-proxy"
        } else {
            environment["ELECTRON_RUN_AS_NODE"] = "1"
        }
        environment["DSH_PERMISSION_MODE"] = "read-only"
        return environment
    }

    // MARK: The prepared runtime

    /// Hold the private extraction (or tiny modern CLI patch) until this
    /// particular turn exits, including when its chat is closed mid-launch.
    final class Runtime: Sendable {
        let executable: URL
        let folder: URL
        let standalone: Bool

        fileprivate init(executable: URL, folder: URL, standalone: Bool) {
            self.executable = executable
            self.folder = folder
            self.standalone = standalone
        }

        deinit {
            let directory = folder
            DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: directory) }
        }
    }

    /// The designated requirement of the installed official Developer ID
    /// distribution. Both identifiers must name the same publisher. Verify
    /// the resource envelope on each launch (its embedded CLI is a script,
    /// not an independently signed Mach-O); a prior marker is not evidence.
    static func publisherSigned(_ app: URL) -> Bool {
        let identity = #"(identifier "com.deepseek.dsh" or identifier "com.deepseek.dsh-desktop") and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "NAN929V4UM""#
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    static func prepareRuntime(app: URL? = appURL, temporaryRoot: URL = FileManager.default.temporaryDirectory,
                               trusted: (URL) -> Bool = publisherSigned) throws -> Runtime {
        guard let app = app?.resolvingSymlinksInPath() else {
            throw AOMAIError(message: "DeepSeek Harness isn't installed (looked for \(bundleID)).")
        }
        guard trusted(app) else {
            throw AOMAIError(message: "DeepSeek Harness isn't the signed DeepSeek release. Reinstall it to use it from AOM.")
        }
        let fm = FileManager.default
        let cli = app.appendingPathComponent("Contents/Resources/runtime/cli/bin/dsh")
        let standalone = fm.isExecutableFile(atPath: cli.path)
        let program = standalone ? cli : app.appendingPathComponent("Contents/MacOS/DeepSeek Harness")
        guard fm.isExecutableFile(atPath: program.path), AOMPathPolicy.resolvesInside(program.path, root: app.path) else {
            throw AOMAIError(message: "DeepSeek Harness has no runnable program inside its signed app.")
        }
        // Do not use a bundle version (or a persistent .complete marker) as
        // authority for executable paths. Only touch a new private directory.
        let folder = temporaryRoot.appendingPathComponent("AOM-DSH-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let runtime = Runtime(executable: program, folder: folder, standalone: standalone)
        if standalone {
            let patch = proxyPatchText(baseURL: proxyBaseURL(ProcessInfo.processInfo.environment))
            try patch.write(to: proxyPatch(in: folder), atomically: true, encoding: .utf8)
        } else {
            let resources = app.appendingPathComponent("Contents/Resources")
            try extract(asar: resources.appendingPathComponent("app.asar"), unpacked: resources.appendingPathComponent("app.asar.unpacked"),
                        subtree: "dsh", into: folder)
            guard fm.fileExists(atPath: binScript(in: folder).path),
                  AOMPathPolicy.resolvesInside(binScript(in: folder).path, root: folder.path) else {
                throw AOMAIError(message: "DeepSeek Harness has no runnable script inside its runtime.")
            }
        }
        return runtime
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
                    guard data.count == size else { throw AOMAIError(message: "The DeepSeek Harness archive is incomplete.") }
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
