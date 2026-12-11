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
    @State private var statuses: [AOMPermission: AOMPermissionStatus] = [:]
    /// 7.35 (P2-06): a permission whose System Settings pane didn't open,
    /// with the way there by hand (as Settings › Permissions shows it).
    @State private var couldNotOpen: AOMPermission?
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    /// 7.42 (U-10): a shortcut that isn't set is recorded here, not only
    /// "Not set" with the way to Settings in a sentence above.
    @State private var recordingRow: String?
    @State private var keyMonitor: Any?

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
                    case 1: permissionsPage
                    default: readyPage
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
            }
            .frame(width: AOMFeatureSize.welcomeWidth)
            // Glass chrome draws its own shadow; nothing is added on top (c.4).
            .aomFloatingSurface(.panel, radius: AOMRadius.panel, inWindow: true)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .aomAnimation(.standard, value: page)
        .onAppear(perform: refresh)
        .aomEvery(2, while: page == 1) { refresh() }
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
                .font(AOMFont.body).foregroundStyle(AOMColor.textSecondary)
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
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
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
                Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            pageTitle("Allow what you'll use",
                      "macOS asks you to approve each kind of access in System Settings. AOM only reads whether it was given.")
            // On the overlay's glass: a card group, whose first row draws no divider.
            AOMCardGroup(footer: "You can skip this and allow access later in Settings › Permissions.") {
                ForEach(Array(AOMPermission.required.enumerated()), id: \.element.id) { index, permission in
                    permissionRow(permission, first: index == 0)
                }
            }
            if let couldNotOpen {
                AOMNotice(.warning, "System Settings didn't open",
                          detail: "Open System Settings › Privacy & Security › \(couldNotOpen.title) and turn on All of MacOS, or skip this for now. AOM checks again when you come back.")
            }
        }
    }

    private func permissionRow(_ permission: AOMPermission, first: Bool) -> some View {
        let status = statuses[permission] ?? .notDetermined
        return AOMSettingRow(permission.title, detail: permission.explanation, symbol: permission.icon, showsDivider: !first) {
            if status == .granted {
                AOMStatusPill("Allowed", tone: .success, symbol: "checkmark.circle.fill")
            } else {
                // The one verb for opening a permission's pane, as on Workspace.
                Button("Allow…") { couldNotOpen = permission.openSettings() ? nil : permission }
                    .help("Opens System Settings › Privacy & Security › \(permission.title)")
                    .accessibilityLabel("Allow \(permission.title) in System Settings")
            }
        }
    }

    private var readyPage: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            pageTitle("You're set", "These shortcuts work from any app. Record one that isn't set, or change them later in Settings.")
            AOMCardGroup {
                shortcutRow("Capture an area", symbol: "viewfinder",
                            keys: CaptureShortcuts.shared.shortcut(for: .captureArea)?.displayString, first: true,
                            record: { CaptureShortcuts.shared.setShortcut($0, for: .captureArea) })
                shortcutRow("Open the clipboard shelf", symbol: "doc.on.clipboard",
                            keys: ClipboardShortcuts.shared.shortcut(for: .history)?.displayString,
                            record: { ClipboardShortcuts.shared.setShortcut($0, for: .history) })
                shortcutRow("Measure the screen", symbol: "ruler",
                            keys: CaptureShortcuts.shared.shortcut(for: .measureScreen)?.displayString,
                            record: { CaptureShortcuts.shared.setShortcut($0, for: .measureScreen) })
                shortcutRow("Search everything in AOM", symbol: "magnifyingglass",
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

    private func shortcutRow(_ title: String, symbol: String, keys: String?, first: Bool = false,
                             record: ((KeyboardShortcut) -> Void)? = nil) -> some View {
        AOMSettingRow(title, symbol: symbol, showsDivider: !first) {
            if let keys, recordingRow != title { AOMKeycap(text: keys) } else if let record {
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
                    .foregroundStyle(AOMColor.textSecondary)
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
        var next: [AOMPermission: AOMPermissionStatus] = [:]
        for permission in AOMPermission.required { next[permission] = permission.status }
        if next != statuses { statuses = next }
    }

    private func finish() {
        UserDefaults.hasSeenTutorial = true
        isPresented = false
    }
}
