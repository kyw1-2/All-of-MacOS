import AppKit

extension ActionExecutor {
    /// Open URL's target (Codex F16): a value with a scheme keeps it — https,
    /// mailto:, tel:, sms:, facetime:, an app's own scheme — and a bare web
    /// address ("apple.com") gets https://. Empty is nil.
    ///
    /// 9.3.1: a server on this Mac ("localhost:8080/x", "127.0.0.1:3000")
    /// gets http://, as Text Actions' Open Link and the browsers do. It got
    /// https://, and the browser said it can't connect.
    static func openURLTarget(_ value: String) -> URL? {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if let colon = raw.firstIndex(of: ":") {
            let scheme = raw[..<colon]
            let rest = raw[raw.index(after: colon)...]
            // "apple.com:8080" or "localhost:8080" is a host and port, not a
            // scheme; "sms:010" and "raycast://x" are schemes.
            let port = rest.prefix(while: { $0 != "/" })
            let looksLikePort = !port.isEmpty && port.allSatisfy(\.isNumber)
                && (scheme.contains(".") || scheme.lowercased() == "localhost")
            if !looksLikePort, let first = scheme.first, first.isLetter,
               scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }),
               let url = URL(string: raw), url.scheme != nil {
                return url
            }
        }
        return URL(string: (isPlainLocalServer(raw) ? "http://" : "https://") + raw)
    }

    /// Pure: an address without a scheme that names this Mac. The two ports
    /// that mean https keep it.
    private static func isPlainLocalServer(_ address: String) -> Bool {
        let host = address.prefix(while: { !"/?#:".contains($0) })
        let rest = address[host.endIndex...]
        let port: Substring = rest.hasPrefix(":") ? rest.dropFirst().prefix(while: \.isNumber) : ""
        guard port != "443", port != "8443" else { return false }
        if host.lowercased() == "localhost" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    /// 8.10 (analysis report P3-2): what the action log keeps of a URL —
    /// its scheme and host, never its path, query, fragment or user info.
    nonisolated static func redactedURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme, !scheme.isEmpty else {
            return "URL"
        }
        guard let host = components.host, !host.isEmpty else { return scheme + ":" }
        let hasMore = !(components.path.isEmpty || components.path == "/") || components.query != nil || components.fragment != nil
        return scheme + "://" + host + (hasMore ? "/…" : "")
    }

    /// The folders apps are installed in, for a lookup by name.
    static let applicationFolders: [URL] = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
    ].map { URL(fileURLWithPath: $0, isDirectory: true) }
        + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]

    /// An app by its name ("Safari" or "Safari.app"): the folders apps are
    /// installed in first, then Launch Services for one elsewhere. 3.4.0
    /// audit: Toggle Application looked a name up among the apps that open a
    /// folder (Finder, Terminal…), so an app given by name that was not
    /// running never launched.
    static func applicationURL(named name: String, in folders: [URL] = applicationFolders,
                               fileManager: FileManager = .default,
                               elsewhere: (String) -> URL? = launchServicesURL(named:)) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else { return nil }
        let file = trimmed.lowercased().hasSuffix(".app") ? trimmed : trimmed + ".app"
        var isFolder: ObjCBool = false
        return folders.lazy.map { $0.appendingPathComponent(file, isDirectory: true) }
            .first { fileManager.fileExists(atPath: $0.path, isDirectory: &isFolder) && isFolder.boolValue }
            ?? elsewhere(trimmed)
    }

    /// AppKit has no other lookup by name (deprecated in macOS 11 in favour
    /// of bundle identifiers, still answering on macOS 27); only reached for
    /// an app outside the standard folders.
    static func launchServicesURL(named name: String) -> URL? {
        NSWorkspace.shared.fullPath(forApplication: name).map { URL(fileURLWithPath: $0) }
    }

    /// One candidate for force-quitting. Kept as a plain value so the target
    /// rule below can be tested without launching or killing anything.
    struct ForceQuitCandidate: Equatable {
        let pid: pid_t
        let bundleID: String?
    }

    /// Which processes to SIGKILL, given the running apps, the configured
    /// target, the frontmost app and this process's own identity.
    ///
    /// Extracted from the executor so the two rules that matter can be tested
    /// directly: an empty target means "the frontmost app", and this process is
    /// never among the results. Getting the second one wrong kills the gesture
    /// engine from inside itself.
    static func forceQuitTargets(
        candidates: [ForceQuitCandidate],
        configuredBundleID: String?,
        frontmostBundleID: String?,
        ownPID: pid_t,
        ownBundleID: String?
    ) -> [ForceQuitCandidate] {
        let selected: [ForceQuitCandidate]
        if let configuredBundleID, !configuredBundleID.isEmpty {
            selected = candidates.filter { $0.bundleID == configuredBundleID }
        } else if let frontmostBundleID {
            selected = candidates.filter { $0.bundleID == frontmostBundleID }
        } else {
            selected = []
        }
        return selected.filter { $0.pid != ownPID && $0.bundleID != ownBundleID }
    }
}
