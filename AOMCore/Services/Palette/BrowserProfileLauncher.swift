import AppKit

public enum BrowserProfileLauncher {
    public struct Profile: Identifiable, Equatable {
        public let id: String
        public let name: String
    }

    public static func profiles(for bundleID: String, support: URL = URL.applicationSupportDirectory) -> [Profile] {
        if let directory = PaletteBrowser.chromiumFamily.first(where: { $0.bundleID == bundleID })?.dataDirectory {
            let file = support.appendingPathComponent(directory).appendingPathComponent("Local State")
            guard let data = try? BoundedFileData.read(from: file, maximumBytes: 8_000_000),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let profile = root["profile"] as? [String: Any],
                  let cache = profile["info_cache"] as? [String: [String: Any]] else { return [] }
            return cache.map { Profile(id: $0.key, name: $0.value["name"] as? String ?? $0.key) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        guard bundleID == "org.mozilla.firefox" else { return [] }
        let file = support.appendingPathComponent("Firefox/profiles.ini")
        guard let data = try? BoundedFileData.read(from: file, maximumBytes: 1_000_000),
              let text = String(data: data, encoding: .utf8) else { return [] }
        var inProfile = false
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            if line.hasPrefix("[") { inProfile = line.hasPrefix("[Profile") }
            guard inProfile, line.hasPrefix("Name="), line.count > 5 else { return nil }
            let name = String(line.dropFirst(5))
            return Profile(id: name, name: name)
        }
    }

    @MainActor
    public static func open(_ url: URL, app: URL, bundleID: String, profile: String?,
                     completion: @escaping (Error?) -> Void = { _ in }) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let profile, !profile.isEmpty {
            if PaletteBrowser.chromiumFamily.contains(where: { $0.bundleID == bundleID }) {
                configuration.arguments = ["--profile-directory=\(profile)", url.absoluteString]
            } else if bundleID == "org.mozilla.firefox" {
                configuration.arguments = ["-P", profile, "-new-tab", url.absoluteString]
            }
        }
        let finished: (NSRunningApplication?, Error?) -> Void = { _, error in
            DispatchQueue.main.async { completion(error) }
        }
        if configuration.arguments.isEmpty {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration, completionHandler: finished)
        } else {
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: app, configuration: configuration, completionHandler: finished)
        }
    }
}

public enum PaletteShortLinks {
    public static func shouldResolve(_ url: URL, domains: [String]) -> Bool {
        guard PaletteBookmarkParser.isOpenable(url), url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
        return domains.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == host }
    }

    public static func resolve(_ url: URL, domains: [String]) async -> URL {
        guard shouldResolve(url, domains: domains) else { return url }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 3
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request, delegate: Redirects(domains: domains)),
              let http = response as? HTTPURLResponse else { return url }
        if (300..<400).contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location"),
           let final = URL(string: location, relativeTo: http.url)?.absoluteURL,
           PaletteBookmarkParser.isOpenable(final), final.user == nil, final.password == nil { return final }
        return (200..<300).contains(http.statusCode) ? http.url ?? url : url
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let domains: [String]
        init(domains: [String]) { self.domains = domains }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, url.user == nil, url.password == nil,
                  PaletteShortLinks.shouldResolve(url, domains: domains) else { completionHandler(nil); return }
            var head = request
            head.httpMethod = "HEAD"
            completionHandler(head)
        }
    }
}
