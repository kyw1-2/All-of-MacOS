import AOMCore
import AppKit
import SwiftUI

private let tutorialStorageKey = "AOMHasSeenTutorial"

extension UserDefaults {
    @StoredFlag(tutorialStorageKey) static var hasSeenTutorial: Bool
}

// The 1.x seven-step `TutorialStep` tour ("Map 30+ gesture types…", "Click {{plus}}")
// was removed in 3.3: nothing referenced it, and first run is the short
// skippable welcome below (contextual help over an up-front tour).

/// First run: a short, skippable setup instead of a tour of the interface
/// (HIG Onboarding; Nova's and Paste's first-launch assistants). Three steps —
/// what AOM does, the access it needs (live status, asked with a reason, never
/// all at once), and how to reach it — then the app itself teaches the rest.
struct TutorialOverlayView: View {
    @ObservedObject private var palette = AOMPaletteShortcutModel.shared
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
    /// with the way there by hand (as Settings › Privacy shows it).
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
                                  if !WelcomeShortcutTarget.move(move.shortcut, to: move.target, from: move.owner) {
                                      GestureHUD.shared.show(title: "The shortcut wasn’t moved", icon: "keyboard", kind: .failure)
                                  }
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
        // 9.3.1: while it listens no key of AOM's works in any app, so it ends
        // when the window loses the keys, as the recorder in Settings does.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recordingRow != nil { stopRecording() }
        }
    }

    // MARK: Pages

    private func pageTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(title)
                .aomText(AOMFont.pageStatus, AOMColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 7.65: the catalog's groups, each with its pages' squircles (the
    /// sidebar's groups, so Welcome never lists a page the app doesn't have).
    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            // 7.40.2: no count to drift ("Ten tools" while the sidebar has more).
            pageTitle("Welcome to All of MacOS", "Tools that work together, one shortcut away.")
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                ForEach(AOMFeatureGroup.allCases) { group in
                    AOMCatalogRow(group.title, detail: group.summary) { groupBadge(group) }
                }
            }
        }
    }

    /// A group's pages as their module squircles, two to a row, in the badge's place.
    private func groupBadge(_ group: AOMFeatureGroup) -> some View {
        let modules = group.tabs.compactMap { AOMModule(tab: $0) }
        let side = (AOMIcon.tileBadge - AOMSpace.x0_5) / 2
        return Grid(alignment: .leading, horizontalSpacing: AOMSpace.x0_5, verticalSpacing: AOMSpace.x0_5) {
            ForEach(Array(stride(from: 0, to: modules.count, by: 2)), id: \.self) { start in
                GridRow { ForEach(modules[start..<min(start + 2, modules.count)], id: \.self) { AOMModuleBadge($0, size: side) } }
            }
        }
        .frame(width: AOMIcon.tileBadge, height: AOMIcon.tileBadge, alignment: .topLeading)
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
                          detail: "Review \(couldNotOpen.title) in System Settings › Privacy & Security. You can also do this later.") {
                    Button("Open System Settings") { AOMSystemSettings.open(.privacy) }
                }
            }
        }
    }

    static func permissionSummary(required: [AOMPermission], statuses: [AOMPermission: AOMPermissionStatus]) -> String {
        PermissionSetupProgress(required: required, statuses: statuses).summary
    }

    private func permissionRow(_ permission: AOMPermission, first: Bool) -> some View {
        AOMPermissionRow(permission: permission, status: statuses[permission] ?? .manualReview, showsDivider: !first) { couldNotOpen = $0 }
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
                            keys: palette.shortcut.displayString)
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

    /// The same recording as Settings › Shortcuts, by its rule: one modifier at
    /// least, Esc stops without a change. 9.3.1: an arrow carries an fn of its
    /// own, which counted as the modifier, so ← alone was taken from every app.
    private func startRecording(_ row: String, _ record: @escaping (KeyboardShortcut) -> Void) {
        stopRecording()
        recordingRow = row
        KeyboardMonitor.beginShortcutRecording()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let shortcut = KeyboardShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
            // Who else has the key is asked after, with a way to move it.
            switch AOMKeyRecorder.answer(to: shortcut, owners: { _ in [] }) {
            case .cancel: stopRecording()
            // 8.3: a key that types (⇧A, ⌥E) is refused with a beep, as in Settings.
            case .refuse: NSSound.beep()
            case .take:
                record(shortcut)
                stopRecording()
            case .wait, .clear: break
            }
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
            .aomPrimaryButton()
            .keyboardShortcut(.defaultAction).aomPrimaryButton()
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
        // 9.6.2: given another one since the question; that one stays.
        guard ownerPrevious.map({ same($0, shortcut) }) == true else {
            guard Self.owner(of: shortcut, except: target) == nil else { return false }
            target.set(shortcut)
            return target.current.map { same($0, shortcut) } == true
        }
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
