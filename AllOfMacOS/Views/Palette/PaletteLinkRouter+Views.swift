import AOMCore
import AppKit
import SwiftUI

/// Settings › Links: the default-browser step, the rules, tracking
/// parameters, app links and the fallback browser.
struct PaletteLinkRouterSettingsView: View {
    @State private var settings = PaletteLinkRouterSettings.load()
    @State private var browsers: [PaletteLinkRouting.Browser] = []
    @State private var isDefault = false
    @State private var message: String?
    @State private var testURL = ""
    @State private var testSource: String?
    @State private var testTurn = 0
    @State private var testResult = ""
    @State private var profiles: [String: [BrowserProfileLauncher.Profile]] = [:]
    /// Apps open now, for a rule's From menu.
    @State private var sourceApps: [SourceApp] = []

    private struct SourceApp: Identifiable {
        let name: String
        let id: String
    }

    private func makeDefault() {
        message = nil
        // Links no rule matches keep going to the browser used until now,
        // unless another one was chosen.
        if let previous = PaletteLinkRouter.shared.currentBrowserBundleID,
           settings.fallbackBrowserBundleID == PaletteLinkRouterSettings().fallbackBrowserBundleID {
            settings.fallbackBrowserBundleID = previous
        }
        PaletteLinkRouter.shared.makeDefaultBrowser { error in
            isDefault = PaletteLinkRouter.shared.isDefaultBrowser
            if let error { message = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            AOMSection("Default Browser",
                       footer: "macOS sends a clicked link to one app. When that is All of MacOS, it removes tracking parameters and passes the link on by your rules. macOS asks you to confirm the change.") {
                AOMSettingRow(isDefault ? "All of MacOS opens your links" : "Links open in your browser directly",
                              detail: !isDefault ? "Make All of MacOS the default browser to use rules."
                                  : settings.isEnabled ? "Rules below decide the browser." : "Turn on the rules below to choose a browser for each link.",
                              symbol: isDefault ? "checkmark.seal" : "safari") {
                    if !isDefault {
                        Button("Make Default Browser…") { makeDefault() }
                    }
                }
            }
            if let message {
                AOMNotice(.error, "All of MacOS isn't the default browser", detail: message) {
                    Button("Try Again") { makeDefault() }
                }
            }
            AOMSection("Rules", footer: "The first rule that matches wins. A rule from one app with no pattern takes every link from that app. Hold ⌥ while clicking a link to choose a browser.") {
                AOMToggleRow("Route links by these rules", symbol: "arrow.triangle.branch", isOn: $settings.isEnabled)
                ForEach($settings.rules) { $rule in
                    AOMConditionRow(canRemove: true, addLabel: "Add Rule", removeLabel: "Remove Rule",
                                    add: { settings.rules.append(PaletteLinkRule()) },
                                    remove: { settings.rules.removeAll { $0.id == rule.id } }) {
                        AOMPopUp("Match", selection: $rule.match, PaletteLinkRule.Match.allCases) { Text($0.title).tag($0) }
                        .labelsHidden()
                        .fixedSize()
                    } value: {
                        HStack(spacing: AOMSpace.x2) {
                            TextField("uos.ac.kr", text: $rule.pattern)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Pattern")
                            Text("open in").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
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
                        .onSubmit { testLink() }
                        .accessibilityLabel("Link to test")
                    // A rule from one app never matched here (9.6.2).
                    if settings.rules.contains(where: { $0.sourceBundleID != nil }) {
                        AOMPopUp("From", selection: $testSource) {
                            Text("Any App").tag(nil as String?)
                            ForEach(Array(Set(settings.rules.compactMap(\.sourceBundleID))).sorted(), id: \.self) { id in
                                Text(sourceApps.first { $0.id == id }?.name ?? AOMAppDisplayName.name(id)).tag(Optional(id))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Button("Test") { testLink() }
                }
            }
            AOMSection("Clean Links") {
                AOMToggleRow("Remove tracking parameters", detail: "utm_source, fbclid, gclid and the names below",
                             symbol: "wand.and.stars", isOn: $settings.removesTracking)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text("Parameters")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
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
            sourceApps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && !AOMApp.isOwn($0.bundleIdentifier ?? "") }
                .compactMap { app in app.bundleIdentifier.map { SourceApp(name: app.localizedName ?? $0, id: $0) } }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            isDefault = PaletteLinkRouter.shared.isDefaultBrowser
        }
        .onChange(of: settings) { _, value in value.save() }
        // Changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isDefault = PaletteLinkRouter.shared.isDefaultBrowser
        }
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
        let settings = settings, source = testSource
        testTurn += 1
        let turn = testTurn
        // A short link takes up to three seconds.
        testResult = "Testing…"
        Task {
            let resolved = await PaletteShortLinks.resolve(url, domains: settings.shortLinkDomains ?? [])
            let cleaned = settings.removesTracking ? PaletteLinkCleaner.clean(resolved, parameters: settings.trackingParameters) : resolved
            let target = PaletteLinkRouter.destination(for: cleaned, settings: settings, source: source)
            // 9.6.2: another link has been tried since.
            guard turn == testTurn else { return }
            let profileName = profiles[target.bundleID]?.first { $0.id == target.profile }?.name ?? target.profile
            let app = browsers.first { $0.bundleID == target.bundleID }?.name ?? AOMAppDisplayName.name(target.bundleID)
            testResult = [app, profileName, target.url.absoluteString].compactMap { $0 }.aomMetaLine()
        }
    }

    private func ruleDestination(_ rule: Binding<PaletteLinkRule>) -> some View {
        let options = profiles[rule.wrappedValue.browserBundleID] ?? []
        return HStack {
            // 7.63 (Choosy's source-app rules): links opened from one app only.
            AOMPopUp("From", selection: rule.sourceBundleID) {
                Text("Any App").tag(nil as String?)
                ForEach(sourceApps) { Text($0.name).tag(Optional($0.id)) }
                if let id = rule.wrappedValue.sourceBundleID, !sourceApps.contains(where: { $0.id == id }) {
                    Text(id).tag(Optional(id))
                }
            }
            .fixedSize()
            AOMPopUp("Destination", selection: Binding(get: { rule.wrappedValue.appBundleID != nil }, set: {
                rule.wrappedValue.appBundleID = $0 ? "" : nil
            })) {
                Text("Browser").tag(false)
                Text("Native App").tag(true)
            }
            .fixedSize()
            if let app = rule.wrappedValue.appBundleID {
                AOMAppField("Open in", none: "Choose an App", bundleID: Binding(get: { app }, set: { rule.wrappedValue.appBundleID = $0 }))
                TextField("URL template ({url} optional)", text: Binding(get: { rule.wrappedValue.urlTemplate ?? "" },
                                                                         set: { rule.wrappedValue.urlTemplate = $0 }))
            } else if !options.isEmpty || rule.wrappedValue.profileID != nil {
                AOMPopUp("Profile", selection: rule.profileID) {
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
        AOMPopUp("Browser", selection: selection) {
            ForEach(browsers) { browser in
                Label {
                    Text(browser.name)
                } icon: {
                    Image(nsImage: AOMIconCache.file(browser.url.path))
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
