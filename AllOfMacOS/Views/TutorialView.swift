import AOMCore
import AppKit
import SwiftUI

private let tutorialStorageKey = "AOMHasSeenTutorial"

extension UserDefaults {
    static var hasSeenTutorial: Bool {
        get { UserDefaults.standard.bool(forKey: tutorialStorageKey) }
        set { UserDefaults.standard.set(newValue, forKey: tutorialStorageKey) }
    }
}

// The 1.x seven-step `TutorialStep` tour ("Map 30+ gesture types…", "Click {{plus}}")
// was removed in 3.3: nothing referenced it, and first run is the short
// skippable welcome below (contextual help over an up-front tour).

/// First run: a short, skippable setup instead of a tour of the interface
/// (HIG Onboarding; Nova's and Paste's first-launch assistants). Three steps —
/// what AOM does, the access it needs (live status, asked with a reason, never
/// all at once), and how to reach it — then the app itself teaches the rest.
struct TutorialOverlayView: View {
    @EnvironmentObject var appState: AppState
    @Binding var isPresented: Bool
    @State private var page = 0
    @State private var shortcutPageHeight: CGFloat?
    @State private var permissionPageHeight: CGFloat?
    @State private var showsOptional = false
    @State private var lastManualCheck: Date?
    private var progress: PermissionSetupProgress {
        PermissionSetupProgress(required: AOMPermission.required, statuses: statuses)
    }
    @State private var statuses: [AOMPermission: AOMPermissionStatus] = [:]
    /// 7.35 (P2-06): a permission whose System Settings pane didn't open,
    /// with the way there by hand (as Settings › Permissions shows it).
    @State private var couldNotOpen: AOMPermission?
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    /// 7.42 (U-10): a shortcut that isn't set is recorded here, not only
    /// "Not set" with the way to Settings in a sentence above.
    @State private var recordingRow: String?
    @State private var keyMonitor: Any?
    /// 7.42.2: a recorded combination another AOM shortcut already holds,
    /// waiting for Move or Cancel.
    @State private var pendingMove: PendingMove?

    struct PendingMove: Identifiable {
        let shortcut: KeyboardShortcut
        let target: WelcomeShortcutTarget
        let owner: WelcomeShortcutTarget
        let id = UUID()
    }

    private static let pageCount = 3
    /// A feature's module squircle: the Workspace tile size (design-336 b.7).
    private static let featureBadge: CGFloat = AOMIcon.tileBadge

    var body: some View {
        ZStack {
            AOMFeatureColor.mediaDim
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                Group {
                    switch page {
                    case 0: welcomePage
                    case 1:
                        // Expanding optional access never pushes the consent
                        // choices or Continue button off the bottom.
                        ScrollView {
                            permissionsPage
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { permissionPageHeight = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: permissionPageHeight)
                    default:
                        // A collision notice can grow taller than the smallest
                        // window. Keep Back and Get Started reachable, and
                        // keep one shortcut picker alive as the notice grows.
                        ScrollView {
                            readyPage
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shortcutPageHeight = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: shortcutPageHeight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, AOMSpace.x6)
                .padding(.top, AOMSpace.x6)
                .padding(.bottom, AOMSpace.x4)
                .transition(.opacity)
                .id(page)
                AOMDivider()
                controls
                    .alert(item: $pendingMove) { move in
                        Alert(title: Text("\(move.shortcut.displayString) is used by \(move.owner.name)"),
                              message: Text("Move it to \(move.target.name)? \(move.owner.name) will have no shortcut until you set one."),
                              primaryButton: .default(Text("Move")) {
                                  WelcomeShortcutTarget.move(move.shortcut, to: move.target, from: move.owner)
                              },
                              secondaryButton: .cancel())
                    }
            }
            .frame(width: AOMFeatureSize.welcomeWidth)
            // Welcome is reading content over another page. Give it its
            // own opaque canvas; glass supplies only the outer chrome.
            .background(AOMColor.canvas, in: RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
            .aomFloatingSurface(.panel, radius: AOMRadius.panel, inWindow: true)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("welcome", [
                "page": page, "checking": progress.isChecking, "complete": progress.complete,
                "monitoringPending": progress.unresolved.contains(.inputMonitoring),
                "optionalExpanded": showsOptional
            ])
#endif
        }
        .aomAnimation(.standard, value: page)
        .onAppear {
            if PresetManager.isUIPreview {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("--aom-preview-welcome-access") { page = 1 }
                if args.contains("--aom-preview-welcome-ready") { page = 2 }
                showsOptional = args.contains("--aom-preview-access-expanded")
            }
        }
        .aomEvery(5, while: page > 0) { refresh() }
        .onChange(of: showsOptional) { _, _ in if page == 1 { refresh() } }
        .onChange(of: page) { _, next in
            if next != Self.pageCount - 1 { stopRecording() }
            if next > 0 { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if page > 0 { refresh() }
        }
        // 7.42 (U-10): Esc skips only on the first step; later it goes back
        // one step, so the access step can't be closed by accident.
        .onExitCommand { if page == 0 { finish() } else { page -= 1 } }
        .onDisappear(perform: stopRecording)
    }

    // MARK: Pages

    private func pageTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(title)
                .font(AOMFont.pageStatus)
                .foregroundStyle(AOMColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The tools in the sidebar, each with its module badge; the four 3.4
    /// Productivity pages share one row.
    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            // 7.40.2: no count to drift ("Ten tools" while the sidebar has more).
            pageTitle("Welcome to All of MacOS", "Tools that work together, one shortcut away.")
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                feature(.capture, "Capture your screen", "Screenshots, recordings, text and measuring, with a preview to copy, edit or drag.")
                feature(.clipboard, "Keep everything you copy", "A searchable clipboard shelf, encrypted on this Mac.")
                feature(.gestures, "Automate what you repeat", "Turn gestures, keys and mouse buttons into actions.")
                feature(.snapping, "Tile your windows", "Drag a window to an edge or zone and it snaps into place.")
                feature(.audio, "Shape every app's sound", "Per-app volume, Magic Boost and an equalizer for each output.")
                feature(.tools, "Keep utilities close", "Finder, network, PDF, media and file tools, one click each.")
                productivityFeature
            }
        }
    }

    /// Folder Rules, Text Actions, Files and Focus: their four squircles in
    /// the badge's place, one line for what they do together.
    private var productivityFeature: some View {
        let modules: [AOMModule] = [.folderRules, .textActions, .files, .focus]
        let side = (Self.featureBadge - AOMSpace.x0_5) / 2
        return HStack(alignment: .top, spacing: AOMSpace.x3) {
            Grid(horizontalSpacing: AOMSpace.x0_5, verticalSpacing: AOMSpace.x0_5) {
                GridRow { ForEach(modules.prefix(2), id: \.self) { AOMModuleBadge($0, size: side) } }
                GridRow { ForEach(modules.suffix(2), id: \.self) { AOMModuleBadge($0, size: side) } }
            }
            .frame(width: Self.featureBadge, height: Self.featureBadge)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Stay in flow").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Text("Folder rules, actions for selected text, a file shelf and focus sessions.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Each tool with its module badge, the same identity the Workspace tiles use.
    private func feature(_ tab: AOMMainTab, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            if let module = AOMModule(tab: tab) {
                AOMModuleBadge(module, size: Self.featureBadge)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var permissionsPage: some View {
        let state = progress
        return VStack(alignment: .leading, spacing: AOMSpace.x4) {
            pageTitle("Allow what you’ll use", "Only macOS can grant access. You can continue now and review this later.")
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x2) {
                    Text(state.summary).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                    Spacer(minLength: AOMSpace.x2)
                    if let lastManualCheck {
                        Text(lastManualCheck.formatted(date: .omitted, time: .standard))
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            .accessibilityLabel("Last manual check at \(lastManualCheck.formatted(date: .omitted, time: .standard))")
                    }
                    Button("Check Again") {
                        refresh()
                        lastManualCheck = Date()
                    }
                    .help("Read permission status without recording or requesting access")
                    .accessibilityLabel("Check permissions again")
                }
                if !state.isChecking {
                    ProgressView(value: Double(state.allowed.count), total: Double(state.required.count))
                        .accessibilityLabel("Required permissions").accessibilityValue(state.summary)
                }
            }
            AOMCardGroup {
                ForEach(Array(state.required.enumerated()), id: \.element.id) { index, permission in
                    permissionRow(permission, first: index == 0)
                }
            }
            DisclosureGroup(isExpanded: $showsOptional) {
                AOMCardGroup(footer: "Optional access never counts toward required setup.") {
                    ForEach(Array(AOMPermission.optional.enumerated()), id: \.element.id) { index, permission in
                        permissionRow(permission, first: index == 0)
                    }
                }
                .padding(.top, AOMSpace.x2)
            } label: {
                Text("Optional & Per-app Permissions").font(AOMFont.headline).foregroundStyle(AOMColor.text)
            }
            if let couldNotOpen {
                AOMNotice(.warning, "System Settings didn’t open",
                          detail: "Review \(couldNotOpen.title) in System Settings › Privacy & Security. You can also do this later.")
            }
        }
    }

    static func permissionSummary(required: [AOMPermission], statuses: [AOMPermission: AOMPermissionStatus]) -> String {
        PermissionSetupProgress(required: required, statuses: statuses).summary
    }

    private func permissionRow(_ permission: AOMPermission, first: Bool) -> some View {
        let status = statuses[permission] ?? .manualReview
        return AOMSettingRow(permission.title, detail: permission.explanation, symbol: permission.icon, showsDivider: !first) {
            if let action = PermissionsSettingsView.action(status) {
                Button(action) { couldNotOpen = permission.openSettings() ? nil : permission }
                    .help("Opens System Settings › Privacy & Security › \(permission.title)")
                    .accessibilityLabel("\(status == .manualReview ? "Review" : "Allow") \(permission.title) in System Settings")
                    .accessibilityValue(status.label)
                    .accessibilityHint(permission.explanation)
            } else {
                AOMStatusPill("Allowed", tone: .success, symbol: "checkmark.circle.fill")
            }
        }
    }

    /// Progress is informational. Someone who doesn’t use a feature can
    /// always finish onboarding without granting its permissions.
    private var completionSummary: some View {
        let state = progress
        return HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Label(state.summary, systemImage: state.complete ? "checkmark.circle" : "info.circle")
                    .font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Text(state.nextStep).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: AOMSpace.x2)
            if !state.complete {
                Button("Review Access") { page = 1 }
                    .disabled(recordingRow != nil)
                    .accessibilityHint("Returns to the permission checks without opening System Settings")
            }
        }
    }

    private var readyPage: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            pageTitle("Your shortcuts", "Choose a launcher key or change these shortcuts later in Settings.")
            completionSummary
            LauncherShortcutSection()
                .disabled(recordingRow != nil)
            AOMCardGroup {
                shortcutRow("Capture an area", symbol: "viewfinder",
                            keys: CaptureShortcuts.shared.shortcut(for: .captureArea)?.displayString, first: true,
                            record: recorder(.capture(.captureArea)))
                shortcutRow("Open the clipboard shelf", symbol: "doc.on.clipboard",
                            keys: ClipboardShortcuts.shared.shortcut(for: .history)?.displayString,
                            record: recorder(.clipboard(.history)))
                shortcutRow("Measure the screen", symbol: "ruler",
                            keys: CaptureShortcuts.shared.shortcut(for: .measureScreen)?.displayString,
                            record: recorder(.capture(.measureScreen)))
                shortcutRow("Search in the AOM window", symbol: "magnifyingglass",
                            keys: AOMPaletteShortcut.current(appState.currentPreset).displayString)
            }
            AOMCardGroup {
                AOMSettingRow("Show AOM in the menu bar", detail: "Capture, clipboard and pause controls one click away",
                              showsDivider: false) {
                    Toggle("Show AOM in the menu bar", isOn: $showMenuBarIcon)
                }
            }
        }
    }

    /// 7.42.2: a recorded combination goes to `target` unless another AOM
    /// shortcut holds it — then Move or Cancel is asked first.
    private func recorder(_ target: WelcomeShortcutTarget) -> (KeyboardShortcut) -> Void {
        { shortcut in
            if let owner = WelcomeShortcutTarget.owner(of: shortcut, except: target) {
                pendingMove = PendingMove(shortcut: shortcut, target: target, owner: owner)
            } else {
                target.set(shortcut)
            }
        }
    }

    private func shortcutRow(_ title: String, symbol: String, keys: String?, first: Bool = false,
                             record: ((KeyboardShortcut) -> Void)? = nil) -> some View {
        AOMSettingRow(title, symbol: symbol, showsDivider: !first) {
            if let keys, recordingRow != title, let record {
                // 7.42.2 (N04): a shortcut that is set changes the same way
                // one that isn't is recorded — click its keys.
                Button { startRecording(title, record) } label: { AOMKeycap(text: keys) }
                    .buttonStyle(.plain)
                    .help("Click, then press a new shortcut for \(title.lowercased())")
                    .accessibilityLabel("Change shortcut for \(title), now \(keys)")
            } else if let keys, recordingRow != title {
                AOMKeycap(text: keys)
                    .help("Change it in Settings › Shortcuts")
            } else if let record {
                Button(recordingRow == title ? "Press the Keys…" : "Record Shortcut") {
                    if recordingRow == title { stopRecording() } else { startRecording(title, record) }
                }
                .controlSize(.small)
                .help(recordingRow == title ? "Press keys with ⌘, ⌥, ⌃ or ⇧; Esc stops" : "Record a shortcut for \(title.lowercased())")
                .accessibilityLabel(recordingRow == title ? "Stop recording" : "Record shortcut for \(title)")
            } else {
                Text("Not set").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The same recording as Settings › Shortcuts: one modifier at least,
    /// Esc stops without a change.
    private func startRecording(_ row: String, _ record: @escaping (KeyboardShortcut) -> Void) {
        stopRecording()
        recordingRow = row
        KeyboardMonitor.beginShortcutRecording()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 { stopRecording(); return nil }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
            guard !mods.isEmpty else { return nil }
            record(KeyboardShortcut(keyCode: event.keyCode, modifiers: mods))
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if recordingRow != nil { KeyboardMonitor.endShortcutRecording() }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        recordingRow = nil
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: AOMSpace.x3) {
            if page == 0 {
                Button("Skip") { finish() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(AOMColor.textGuide)
            } else {
                Button("Back") { page -= 1 }
                    .buttonStyle(.borderless)
            }
            Spacer()
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? AOMColor.accent : AOMColor.textTertiary)
                        .frame(width: index == page ? AOMSpace.x4 : AOMIcon.dot, height: AOMIcon.dot)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(page + 1) of \(Self.pageCount)")
            Spacer()
            Button(page == Self.pageCount - 1 ? "Get Started" : "Continue") {
                if page == Self.pageCount - 1 { finish() } else { page += 1 }
            }
            .buttonStyle(AOMPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction).buttonStyle(AOMPrimaryButtonStyle())
        }
        // The page's own margin, so Skip and Continue line up with its text.
        .padding(.horizontal, AOMSpace.x6)
        .frame(height: AOMSize.rowDetail + AOMSpace.x1)
    }

    private func refresh() {
        let next = PermissionSetupProgress.check(page == 1 && showsOptional ? .welcomeExpanded : .core)
        if next != statuses { statuses = next }
        if let couldNotOpen, next[couldNotOpen] == .granted { self.couldNotOpen = nil }
    }

    private func finish() {
        UserDefaults.hasSeenTutorial = true
        isPresented = false
    }
}


/// 7.42.2 (7.42.1 menu bar report, earlier item 2): a shortcut the welcome
/// sets, and which other AOM shortcut already holds a combination — so one
/// key never ends up with two owners.
@MainActor
enum WelcomeShortcutTarget: Equatable {
    case capture(CaptureShortcutAction)
    case clipboard(ClipboardShortcuts.Command)

    var name: String {
        switch self {
        case .capture(let action): action.displayName
        case .clipboard(let command): command.title
        }
    }

    var current: KeyboardShortcut? {
        switch self {
        case .capture(let action): CaptureShortcuts.shared.shortcut(for: action)
        case .clipboard(let command): ClipboardShortcuts.shared.shortcut(for: command)
        }
    }

    func set(_ shortcut: KeyboardShortcut?) {
        switch self {
        case .capture(let action): CaptureShortcuts.shared.setShortcut(shortcut, for: action)
        case .clipboard(let command): ClipboardShortcuts.shared.setShortcut(shortcut, for: command)
        }
    }

    nonisolated static func same(_ a: KeyboardShortcut, _ b: KeyboardShortcut) -> Bool {
        let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]
        return a.keyCode == b.keyCode && a.modifiers.intersection(mask) == b.modifiers.intersection(mask)
    }

    /// The other capture or clipboard shortcut set to `shortcut`, if any.
    static func owner(of shortcut: KeyboardShortcut, except target: WelcomeShortcutTarget) -> WelcomeShortcutTarget? {
        let all = CaptureShortcutAction.allCases.map { WelcomeShortcutTarget.capture($0) }
            + ClipboardShortcuts.Command.allCases.map { WelcomeShortcutTarget.clipboard($0) }
        return all.first { $0 != target && $0.current.map { same($0, shortcut) } == true }
    }

    /// The holder lets go and `target` takes it. If `target` doesn't hold
    /// it afterwards, both go back to what they had.
    @discardableResult
    static func move(_ shortcut: KeyboardShortcut, to target: WelcomeShortcutTarget, from owner: WelcomeShortcutTarget) -> Bool {
        let previous = target.current
        let ownerPrevious = owner.current
        owner.set(nil)
        target.set(shortcut)
        guard target.current.map({ same($0, shortcut) }) == true else {
            target.set(previous)
            owner.set(ownerPrevious)
            return false
        }
        return true
    }
}
