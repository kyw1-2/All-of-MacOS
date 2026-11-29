import AppKit
import SwiftUI

/// A link rule: links whose host (or URL) matches open in one browser.
struct PaletteLinkRule: Codable, Equatable, Identifiable {
    enum Match: String, Codable, CaseIterable, Identifiable {
        case hostContains, hostIs, urlContains, urlStartsWith
        var id: String { rawValue }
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

    func appURL(for url: URL) -> URL? {
        guard let urlTemplate, !urlTemplate.isEmpty else { return url }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#%")
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        guard let target = URL(string: urlTemplate.replacingOccurrences(of: "{url}", with: encoded)),
              let scheme = target.scheme?.lowercased(), !["file", "javascript", "data"].contains(scheme) else { return nil }
        return target
    }

    func matches(_ url: URL) -> Bool {
        let needle = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        guard isEnabled, !needle.isEmpty else { return false }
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

    static func destination(for url: URL, settings: PaletteLinkRouterSettings, ownBundleID: String?,
                            isInstalled: (String) -> Bool) -> Destination {
        func available(_ id: String) -> Bool {
            id != ownBundleID && !id.hasPrefix("com.kyw.allofmacos") && isInstalled(id)
        }
        if settings.isEnabled, let rule = settings.rules.first(where: { $0.matches(url) }) {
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
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, id != own,
                  !id.hasPrefix("com.kyw.allofmacos"), seen.insert(id).inserted else { return nil }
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
        return Bundle(url: handler)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// The browser that opens web links now, when it is not AOM.
    var currentBrowserBundleID: String? {
        guard let probe = URL(string: "https://example.com"),
              let handler = NSWorkspace.shared.urlForApplication(toOpen: probe),
              let id = Bundle(url: handler)?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, !id.hasPrefix("com.kyw.allofmacos") else { return nil }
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
    func route(_ url: URL, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        let settings = self.settings
        let domains = settings.shortLinkDomains ?? []
        if PaletteShortLinks.shouldResolve(url, domains: domains) {
            Task {
                let resolved = await PaletteShortLinks.resolve(url, domains: domains)
                deliver(resolved, settings: settings, modifiers: modifiers)
            }
        } else {
            deliver(url, settings: settings, modifiers: modifiers)
        }
    }

    private func deliver(_ url: URL, settings: PaletteLinkRouterSettings, modifiers: NSEvent.ModifierFlags) {
        let cleaned = settings.removesTracking ? PaletteLinkCleaner.clean(url, parameters: settings.trackingParameters) : url
        if modifiers.contains(.option) {
            showPicker(for: cleaned)
            return
        }
        let target = Self.destination(for: cleaned, settings: settings)
        if target.isApp, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) {
            NSWorkspace.shared.open([target.url], withApplicationAt: app, configuration: .init()) { _, error in
                if error != nil { Task { @MainActor in self.open(cleaned, in: settings.fallbackBrowserBundleID) } }
            }
        } else {
            open(target.isApp ? cleaned : target.url,
                 in: target.isApp ? settings.fallbackBrowserBundleID : target.bundleID, profile: target.profile)
        }
    }

    static func destination(for url: URL, settings: PaletteLinkRouterSettings) -> PaletteLinkRouting.Destination {
        PaletteLinkRouting.destination(for: url, settings: settings, ownBundleID: Bundle.main.bundleIdentifier) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
    }

    private func open(_ url: URL, in bundleID: String, profile: String? = nil) {
        let isAOM = bundleID == Bundle.main.bundleIdentifier || bundleID.hasPrefix("com.kyw.allofmacos")
        let selected = isAOM ? "com.apple.Safari" : bundleID
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: selected) {
            BrowserProfileLauncher.open(url, app: app, bundleID: selected, profile: profile) { error in
                if error != nil, profile != nil { self.open(url, in: selected) }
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
            item.image = NSWorkspace.shared.icon(forFile: browser.url.path)
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
        AOMOverlayActivation.activateForOverlay()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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

/// Settings › Links: the default-browser step, the rules, tracking
/// parameters, app links and the fallback browser.
struct PaletteLinkRouterSettingsView: View {
    @State private var settings = PaletteLinkRouterSettings.load()
    @State private var browsers: [PaletteLinkRouting.Browser] = []
    @State private var isDefault = false
    @State private var message: String?
    @State private var testURL = ""
    @State private var testResult = ""
    @State private var profiles: [String: [BrowserProfileLauncher.Profile]] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            AOMSection("Default browser",
                       footer: "macOS sends a clicked link to one app. When that is All of MacOS, it removes tracking parameters and passes the link on by your rules. macOS asks you to confirm the change.") {
                AOMSettingRow(isDefault ? "All of MacOS opens your links" : "Links open in your browser directly",
                              detail: isDefault ? "Rules below decide the browser." : "Make All of MacOS the default browser to use rules.",
                              symbol: isDefault ? "checkmark.seal" : "safari") {
                    if !isDefault {
                        Button("Make Default Browser…") {
                            // Links no rule matches keep going to the browser
                            // used until now, unless another one was chosen.
                            if let previous = PaletteLinkRouter.shared.currentBrowserBundleID,
                               settings.fallbackBrowserBundleID == PaletteLinkRouterSettings().fallbackBrowserBundleID {
                                settings.fallbackBrowserBundleID = previous
                            }
                            PaletteLinkRouter.shared.makeDefaultBrowser { error in
                                isDefault = PaletteLinkRouter.shared.isDefaultBrowser
                                if let error { message = "Couldn't change the default browser because \(error.localizedDescription)" }
                            }
                        }
                    }
                }
            }
            if let message {
                AOMNotice(.error, message)
            }
            AOMSection("Rules", footer: "The first rule that matches wins. Hold ⌥ while clicking a link to choose a browser.") {
                AOMToggleRow("Route links by these rules", symbol: "arrow.triangle.branch", isOn: $settings.isEnabled)
                ForEach($settings.rules) { $rule in
                    AOMConditionRow(canRemove: true, addLabel: "Add Rule", removeLabel: "Remove Rule",
                                    add: { settings.rules.append(PaletteLinkRule()) },
                                    remove: { settings.rules.removeAll { $0.id == rule.id } }) {
                        Picker("Match", selection: $rule.match) {
                            ForEach(PaletteLinkRule.Match.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    } value: {
                        HStack(spacing: AOMSpace.x2) {
                            TextField("uos.ac.kr", text: $rule.pattern)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Pattern")
                            Text("open in").font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                            if rule.appBundleID == nil {
                                browserPicker($rule.browserBundleID)
                                    .onChange(of: rule.browserBundleID) { _, _ in rule.profileID = nil }
                            }
                        }
                    }
                    ruleDestination($rule)
                }
                if settings.rules.isEmpty {
                    AOMInlineEmpty(symbol: "arrow.triangle.branch", message: "No rules yet.", actionTitle: "Add Rule") {
                        settings.rules.append(PaletteLinkRule())
                    }
                }
                AOMSettingRow("Other links open in", symbol: "globe") { browserPicker($settings.fallbackBrowserBundleID) }
                AOMSettingRow("Test a link", detail: testResult, symbol: "link") {
                    TextField("https://…", text: $testURL).textFieldStyle(.roundedBorder)
                    Button("Test") { testLink() }
                }
            }
            AOMSection("Clean links") {
                AOMToggleRow("Remove tracking parameters", detail: "utm_source, fbclid, gclid and the names below",
                             symbol: "wand.and.stars", isOn: $settings.removesTracking)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text("Parameters")
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                    AOMTokenField(tokens: $settings.trackingParameters, placeholder: "Add parameter",
                                  suggestions: ["utm_*", "fbclid", "gclid", "si", "igshid", "mc_cid", "mc_eid", "msclkid", "yclid", "ref_src"],
                                  normalize: { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.lowercased() })
                        .disabled(!settings.removesTracking)
                        .accessibilityLabel("Tracking parameters")
                }
                .padding(.leading, AOMSpace.rowSymbolInset)
                .padding(.trailing, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
                .frame(maxWidth: .infinity, alignment: .leading)
                AOMSettingRow("Resolve short links", detail: "Only these domains get a HEAD request",
                              symbol: "arrow.turn.up.right") {
                    AOMTokenField(tokens: Binding(get: { settings.shortLinkDomains ?? [] },
                                                  set: { settings.shortLinkDomains = $0 }),
                                  placeholder: "Add domain", suggestions: ["bit.ly", "t.co", "tinyurl.com"],
                                  normalize: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                }
                AOMToggleRow("Open Figma, Zoom and Notion links in their apps", detail: "Only when the app is installed",
                             symbol: "app.badge", isOn: $settings.opensAppLinks)
            }
        }
        .onAppear {
            browsers = PaletteLinkRouting.installedBrowsers()
            isDefault = PaletteLinkRouter.shared.isDefaultBrowser
        }
        .onChange(of: settings) { _, value in value.save() }
        .task(id: browsers.map(\.bundleID)) {
            let ids = browsers.map(\.bundleID)
            profiles = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: ids.map { ($0, BrowserProfileLauncher.profiles(for: $0)) })
            }.value
        }
    }

    private func testLink() {
        guard let url = URL(string: testURL), PaletteBookmarkParser.isOpenable(url) else {
            testResult = "Enter an HTTP or HTTPS URL."
            return
        }
        let settings = settings
        Task {
            let resolved = await PaletteShortLinks.resolve(url, domains: settings.shortLinkDomains ?? [])
            let cleaned = settings.removesTracking ? PaletteLinkCleaner.clean(resolved, parameters: settings.trackingParameters) : resolved
            let target = PaletteLinkRouter.destination(for: cleaned, settings: settings)
            let profileName = profiles[target.bundleID]?.first { $0.id == target.profile }?.name ?? target.profile
            testResult = [target.bundleID, profileName, target.url.absoluteString].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private func ruleDestination(_ rule: Binding<PaletteLinkRule>) -> some View {
        let options = profiles[rule.wrappedValue.browserBundleID] ?? []
        return HStack {
            Picker("Destination", selection: Binding(get: { rule.wrappedValue.appBundleID != nil }, set: {
                rule.wrappedValue.appBundleID = $0 ? "" : nil
            })) {
                Text("Browser").tag(false)
                Text("Native App").tag(true)
            }
            .fixedSize()
            if let app = rule.wrappedValue.appBundleID {
                TextField("App bundle ID", text: Binding(get: { app }, set: { rule.wrappedValue.appBundleID = $0 }))
                TextField("URL template ({url} optional)", text: Binding(get: { rule.wrappedValue.urlTemplate ?? "" },
                                                                         set: { rule.wrappedValue.urlTemplate = $0 }))
                Button("Choose App…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    guard panel.runModal() == .OK, let url = panel.url,
                          let id = Bundle(url: url)?.bundleIdentifier else { return }
                    rule.wrappedValue.appBundleID = id
                }
            } else if !options.isEmpty || rule.wrappedValue.profileID != nil {
                Picker("Profile", selection: rule.profileID) {
                    Text("Default").tag(nil as String?)
                    ForEach(options) { Text($0.name).tag(Optional($0.id)) }
                    if let id = rule.wrappedValue.profileID, !options.contains(where: { $0.id == id }) {
                        Text(id).tag(Optional(id))
                    }
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, AOMSpace.rowInset)
    }

    private func browserPicker(_ selection: Binding<String>) -> some View {
        Picker("Browser", selection: selection) {
            ForEach(browsers) { browser in
                Label {
                    Text(browser.name)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: browser.url.path))
                }
                .tag(browser.bundleID)
            }
            if !browsers.contains(where: { $0.bundleID == selection.wrappedValue }) {
                Text(selection.wrappedValue).tag(selection.wrappedValue)
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// The settings above in a sheet, opened from ⌘K ("Link Rules…") until
/// Settings › Links hosts them.
struct PaletteLinkRouterSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    Text("Link Rules").font(AOMFont.title)
                    PaletteLinkRouterSettingsView()
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .aomPrimaryButton()
            }
            .padding(AOMSpace.x4)
        }
        .frame(width: 720, height: 600)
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
