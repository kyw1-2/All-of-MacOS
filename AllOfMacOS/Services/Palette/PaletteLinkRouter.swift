import AOMCore
import AppKit
import SwiftUI

/// A link rule: links whose host (or URL) matches open in one browser.
struct PaletteLinkRule: Codable, Equatable, Identifiable {
    enum Match: String, Codable, CaseIterable, Identifiable {
        case hostContains, hostIs, urlContains, urlStartsWith
        var title: String {
            switch self {
            case .hostContains: return "Host contains"
            case .hostIs: return "Host is"
            case .urlContains: return "URL contains"
            case .urlStartsWith: return "URL starts with"
            }
        }
    }

    var id = UUID()
    var match: Match = .hostContains
    var pattern: String = ""
    /// The app the link opens in.
    var browserBundleID: String = "com.apple.Safari"
    var isEnabled = true
    var profileID: String?
    var appBundleID: String?
    var urlTemplate: String?
    /// 7.63 (Ghidra report §2 #3, Choosy's source-app rules): only links
    /// opened from this app. With no pattern the rule takes every link from
    /// it ("Slack's links open in the work browser").
    var sourceBundleID: String?

    func appURL(for url: URL) -> URL? {
        guard let urlTemplate, !urlTemplate.isEmpty else { return url }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#%")
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        guard let target = URL(string: urlTemplate.replacingOccurrences(of: "{url}", with: encoded)),
              let scheme = target.scheme?.lowercased(), !["file", "javascript", "data"].contains(scheme) else { return nil }
        return target
    }

    func matches(_ url: URL, from source: String? = nil) -> Bool {
        guard isEnabled else { return false }
        let fromApp = !(sourceBundleID ?? "").isEmpty
        if fromApp, sourceBundleID != source { return false }
        let needle = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return fromApp }
        let host = url.host?.lowercased() ?? ""
        let whole = url.absoluteString.lowercased()
        switch match {
        case .hostContains: return host.contains(needle)
        case .hostIs: return host == needle || host == "www." + needle
        case .urlContains: return whole.contains(needle)
        case .urlStartsWith: return whole.hasPrefix(needle)
        }
    }
}

/// Settings › Links (design-340 b.17). Stored as JSON under
/// `AOMPaletteLinkRouter`.
struct PaletteLinkRouterSettings: Codable, Equatable {
    /// Route links (only does anything once AOM is the default browser).
    var isEnabled = false
    var removesTracking = true
    /// Exact names, or a prefix with * ("utm_*").
    var trackingParameters = ["utm_*", "fbclid", "gclid", "si", "igshid", "mc_cid", "mc_eid", "msclkid", "yclid"]
    /// Where links no rule matches go; never AOM itself.
    var fallbackBrowserBundleID = "com.apple.Safari"
    /// Figma, Zoom and Notion links open their apps when installed.
    var opensAppLinks = true
    var shortLinkDomains: [String]?
    var rules: [PaletteLinkRule] = [
        PaletteLinkRule(match: .hostContains, pattern: "uos.ac.kr", browserBundleID: "com.apple.Safari"),
        // The user's examples (steer f9dff59d): GitHub and local servers in Chrome.
        PaletteLinkRule(match: .hostContains, pattern: "github.com", browserBundleID: "com.google.Chrome"),
        PaletteLinkRule(match: .hostIs, pattern: "localhost", browserBundleID: "com.google.Chrome"),
    ]

    static let storageKey = "AOMPaletteLinkRouter"

    static func load(from defaults: UserDefaults = .standard) -> PaletteLinkRouterSettings {
        defaults.decoded(Self.self, forKey: Self.storageKey) ?? .init()
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.setEncoded(self, forKey: Self.storageKey)
    }
}

enum PaletteLinkCleaner {
    /// `url` without tracking parameters; the order of the others, the
    /// fragment and their encoding stay as they were.
    static func clean(_ url: URL, parameters: [String]) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems, !items.isEmpty else { return url }
        let kept = items.filter { item in !parameters.contains { matches(item.name, pattern: $0) } }
        guard kept.count != items.count else { return url }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url ?? url
    }

    /// "utm_*" matches utm_source; other names match exactly, without case.
    static func matches(_ name: String, pattern: String) -> Bool {
        let name = name.lowercased()
        let pattern = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        guard !pattern.isEmpty else { return false }
        if pattern.hasSuffix("*") { return name.hasPrefix(String(pattern.dropLast())) }
        return name == pattern
    }
}

enum PaletteLinkRouting {
    struct AppLink: Equatable {
        let bundleID: String
        let url: URL
    }

    /// The desktop app's own link for a Figma, Zoom or Notion page, or nil.
    static func appLink(for url: URL) -> AppLink? {
        guard let host = url.host?.lowercased(), url.scheme?.lowercased().hasPrefix("http") == true else { return nil }
        let path = url.path
        if host == "figma.com" || host.hasSuffix(".figma.com") {
            guard path.hasPrefix("/file/") || path.hasPrefix("/design/") || path.hasPrefix("/board/") || path.hasPrefix("/proto/"),
                  let source = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return nil
            }
            // Work on the encoded path: a file name in Korean stays escaped.
            let segments = source.percentEncodedPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            guard let kind = segments.first, !kind.isEmpty else { return nil }
            var components = URLComponents()
            components.scheme = "figma"
            components.host = String(kind)
            components.percentEncodedPath = "/" + segments.dropFirst().joined(separator: "/")
            components.percentEncodedQuery = source.percentEncodedQuery
            return components.url.map { AppLink(bundleID: "com.figma.Desktop", url: $0) }
        }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") {
            let parts = path.split(separator: "/")
            guard parts.count >= 2, parts[0] == "j" || parts[0] == "my", let meeting = parts.last,
                  meeting.allSatisfy(\.isNumber) else { return nil }
            var components = URLComponents()
            components.scheme = "zoommtg"
            components.host = "zoom.us"
            components.path = "/join"
            var query = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(meeting))]
            if let password = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "pwd" })?.value {
                query.append(URLQueryItem(name: "pwd", value: password))
            }
            components.queryItems = query
            return components.url.map { AppLink(bundleID: "us.zoom.xos", url: $0) }
        }
        if host == "notion.so" || host.hasSuffix(".notion.so") || host == "notion.site" || host.hasSuffix(".notion.site") {
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            components.scheme = "notion"
            return components.url.map { AppLink(bundleID: "notion.id", url: $0) }
        }
        return nil
    }

    struct Destination: Equatable {
        let bundleID: String
        let url: URL
        var profile: String?
        var isApp = false
    }

    static func destination(for url: URL, settings: PaletteLinkRouterSettings, source: String? = nil, ownBundleID: String?,
                            isInstalled: (String) -> Bool) -> Destination {
        func available(_ id: String) -> Bool {
            id != ownBundleID && !AOMApp.isOwn(id) && isInstalled(id)
        }
        if settings.isEnabled, let rule = settings.rules.first(where: { $0.matches(url, from: source) }) {
            if let app = rule.appBundleID, available(app), let target = rule.appURL(for: url) {
                return Destination(bundleID: app, url: target, isApp: true)
            }
            if rule.appBundleID == nil, available(rule.browserBundleID) {
                return Destination(bundleID: rule.browserBundleID, url: url, profile: rule.profileID)
            }
        }
        if settings.opensAppLinks, let app = appLink(for: url), available(app.bundleID) {
            return Destination(bundleID: app.bundleID, url: app.url, isApp: true)
        }
        let fallback = available(settings.fallbackBrowserBundleID) ? settings.fallbackBrowserBundleID : "com.apple.Safari"
        return Destination(bundleID: fallback, url: url)
    }

    struct Browser: Identifiable, Equatable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
        let url: URL
    }

    /// Apps that open web links, AOM itself left out.
    @MainActor
    static func installedBrowsers() -> [Browser] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url in
            guard let id = PaletteApplications.readBundleID(url), id != own,
                  !AOMApp.isOwn(id), seen.insert(id).inserted else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return Browser(bundleID: id, name: name, url: url)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Opens links the user clicks elsewhere once AOM is the default browser:
/// tracking parameters removed, app links to their apps, then the rules and
/// the fallback browser; ⌥ held shows a browser menu at the pointer. Only
/// the rule that matched is logged.
@MainActor
final class PaletteLinkRouter {
    static let shared = PaletteLinkRouter()

    /// 7.27: decoded once per change of the defaults, not on every link.
    var settings: PaletteLinkRouterSettings {
        let generation = AOMDefaultsGeneration.current
        if let cachedSettings, cachedSettings.generation == generation { return cachedSettings.value }
        let value = PaletteLinkRouterSettings.load()
        cachedSettings = (generation, value)
        return value
    }
    private var cachedSettings: (generation: UInt64, value: PaletteLinkRouterSettings)?

    /// Whether macOS sends web links to AOM.
    var isDefaultBrowser: Bool {
        guard let probe = URL(string: "https://example.com"),
              let handler = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return PaletteAppInfo.value("CFBundleIdentifier", of: handler) == Bundle.main.bundleIdentifier
    }

    /// The browser that opens web links now, when it is not AOM.
    var currentBrowserBundleID: String? {
        guard let probe = URL(string: "https://example.com"),
              let handler = NSWorkspace.shared.urlForApplication(toOpen: probe),
              let id = PaletteAppInfo.value("CFBundleIdentifier", of: handler),
              !AOMApp.isOwn(id) else { return nil }
        return id
    }

    /// Asks macOS to make AOM the default browser; macOS shows its own
    /// confirmation first. AOM must declare the http and https URL schemes
    /// in Info.plist for this to succeed.
    func makeDefaultBrowser(completion: @escaping (Error?) -> Void) {
        let app = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { error in
            guard error == nil else { DispatchQueue.main.async { completion(error) }; return }
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https") { error in
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    /// AppDelegate hands every http and https URL it is asked to open here.
    /// `source`: the bundle ID of the app that opened the link, if known.
    func route(_ url: URL, from source: String? = nil, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        let settings = self.settings
        let domains = settings.shortLinkDomains ?? []
        if PaletteShortLinks.shouldResolve(url, domains: domains) {
            Task {
                let resolved = await PaletteShortLinks.resolve(url, domains: domains)
                deliver(resolved, source: source, settings: settings, modifiers: modifiers)
            }
        } else {
            deliver(url, source: source, settings: settings, modifiers: modifiers)
        }
    }

    private func deliver(_ url: URL, source: String?, settings: PaletteLinkRouterSettings, modifiers: NSEvent.ModifierFlags) {
        let cleaned = settings.removesTracking ? PaletteLinkCleaner.clean(url, parameters: settings.trackingParameters) : url
        if modifiers.contains(.option) {
            showPicker(for: cleaned)
            return
        }
        let target = Self.destination(for: cleaned, settings: settings, source: source)
        if target.isApp, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) {
            NSWorkspace.shared.open([target.url], withApplicationAt: app, configuration: .init()) { _, error in
                if error != nil { Task { @MainActor in self.open(cleaned, in: settings.fallbackBrowserBundleID) } }
            }
        } else {
            open(target.isApp ? cleaned : target.url,
                 in: target.isApp ? settings.fallbackBrowserBundleID : target.bundleID, profile: target.profile)
        }
    }

    static func destination(for url: URL, settings: PaletteLinkRouterSettings, source: String? = nil) -> PaletteLinkRouting.Destination {
        PaletteLinkRouting.destination(for: url, settings: settings, source: source, ownBundleID: Bundle.main.bundleIdentifier) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
    }

    private func open(_ url: URL, in bundleID: String, profile: String? = nil) {
        let isAOM = AOMApp.isOwn(bundleID)
        let selected = isAOM ? "com.apple.Safari" : bundleID
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: selected) {
            BrowserProfileLauncher.open(url, app: app, bundleID: selected, profile: profile) { error in
                guard let error else { return }
                if profile != nil { self.open(url, in: selected); return }
                // 9.3.1: a browser that doesn't start (just removed, damaged)
                // took the link with it, and the click did nothing.
                if selected != "com.apple.Safari" { self.open(url, in: "com.apple.Safari"); return }
                GestureHUD.shared.show(title: "Link Not Opened", detail: error.localizedDescription)
            }
        } else if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            BrowserProfileLauncher.open(url, app: safari, bundleID: "com.apple.Safari", profile: nil)
        }
    }

    /// The ⌥ menu: every installed browser with its icon, at the pointer.
    func showPicker(for url: URL) {
        let menu = NSMenu(title: "Open With")
        menu.addItem(withTitle: url.host ?? url.absoluteString, action: nil, keyEquivalent: "").isEnabled = false
        for browser in PaletteLinkRouting.installedBrowsers() {
            let item = PaletteLinkPickerItem(title: browser.name, url: url, appURL: browser.url)
            // A copy: the icon is shared, and its size was changed for every
            // other place that shows it.
            let icon = AOMIconCache.file(browser.url.path).copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        // The link brings AOM forward, and a menu that is open by then closes
        // at once. After Esc the app at work gets the keys back (AOMStandIn).
        AOMStandIn.onceInFront { menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    }
}

private final class PaletteLinkPickerItem: NSMenuItem {
    let link: URL
    let appURL: URL

    init(title: String, url: URL, appURL: URL) {
        self.link = url
        self.appURL = appURL
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func choose() {
        NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// The palette's launch hook (AOMProductivityModules.start, integrator):
/// the hold-⌘ shortcut sheet's monitors when its switch is on.
@MainActor
enum PaletteModule {
    static func start() {
        PaletteShortcutSheet.shared.start()
    }
}
