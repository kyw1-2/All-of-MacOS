import AppKit
import SwiftUI
import WebKit

/// UI preferences live outside the encrypted archive; old Settings payloads
/// continue decoding without introducing required Codable keys.
@MainActor
final class ClipboardPreferences: ObservableObject {
    static let shared = ClipboardPreferences()
    private let defaults: UserDefaults
    enum Modifier: String, CaseIterable, Identifiable {
        case command, option, control, shift
        var id: String { rawValue }
        var symbol: String { switch self { case .command: return "⌘"; case .option: return "⌥"; case .control: return "⌃"; case .shift: return "⇧" } }
        var eventModifiers: EventModifiers { switch self { case .command: return .command; case .option: return .option; case .control: return .control; case .shift: return .shift } }
        var flags: NSEvent.ModifierFlags { switch self { case .command: return .command; case .option: return .option; case .control: return .control; case .shift: return .shift } }
    }
    @Published var quickModifier: Modifier { didSet { defaults.set(quickModifier.rawValue, forKey: "AOMClipboardQuickModifier"); if quickModifier == plainModifier { plainModifier = .shift } } }
    @Published var plainModifier: Modifier { didSet { defaults.set(plainModifier.rawValue, forKey: "AOMClipboardPlainModifier") } }
    @Published var networkPreviews: Bool {
        didSet {
            defaults.set(networkPreviews, forKey: "AOMClipboardNetworkPreviews")
            if !networkPreviews { ClipboardLinkMetadataStore.shared.removeAll() }
        }
    }
    /// Link cards look pages up for their title, site name and image (parity
    /// gap P03). Off by default, and effective only while `networkPreviews`
    /// is on too; turning either off forgets everything fetched.
    @Published var linkCards: Bool {
        didSet {
            defaults.set(linkCards, forKey: Self.linkCardsKey)
            if !linkCards { ClipboardLinkMetadataStore.shared.removeAll() }
        }
    }
    static let linkCardsKey = "AOMClipboardLinkCards"
    @Published var showInScreenCapture: Bool { didSet { defaults.set(showInScreenCapture, forKey: "AOMClipboardShowInScreenCapture"); NotificationCenter.default.post(name: Self.changed, object: nil) } }
    @Published var compact: Bool { didSet { defaults.set(compact, forKey: "AOMClipboardCompact"); NotificationCenter.default.post(name: Self.changed, object: nil) } }
    /// 7.22: cards, the stack and the launcher blur items that look like a
    /// credential until they are revealed. On by default. Covers shoulder-
    /// surfing and screen sharing, not other software on the Mac.
    @Published var concealSecrets: Bool { didSet { defaults.set(concealSecrets, forKey: Self.concealSecretsKey); NotificationCenter.default.post(name: Self.changed, object: nil) } }
    static let concealSecretsKey = "AOMClipboardConcealSecrets"
    static let changed = Notification.Name("AOMClipboardPresentationChanged")
    private var settingsObserver: NSObjectProtocol?
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        quickModifier = Modifier(rawValue: defaults.string(forKey: "AOMClipboardQuickModifier") ?? "command") ?? .command
        plainModifier = Modifier(rawValue: defaults.string(forKey: "AOMClipboardPlainModifier") ?? "shift") ?? .shift
        networkPreviews = defaults.bool(forKey: "AOMClipboardNetworkPreviews")
        linkCards = defaults.bool(forKey: Self.linkCardsKey)
        showInScreenCapture = defaults.object(forKey: "AOMClipboardShowInScreenCapture") as? Bool ?? true
        compact = defaults.bool(forKey: "AOMClipboardCompact")
        concealSecrets = defaults.object(forKey: Self.concealSecretsKey) as? Bool ?? true
        if quickModifier == .shift { quickModifier = .command }
        if plainModifier == .command || plainModifier == quickModifier { plainModifier = .shift }
        // 3.4.0 audit: Reset Preferences and Restore Backup change these keys
        // underneath; the values read at launch stayed in force (link
        // previews went on fetching after a reset turned them off) until AOM
        // was reopened. Both post .aomSettingChanged.
        settingsObserver = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadFromDefaults() }
        }
    }

    /// Takes what the defaults hold now; only values that differ are set.
    func reloadFromDefaults() {
        let quick = Modifier(rawValue: defaults.string(forKey: "AOMClipboardQuickModifier") ?? "command") ?? .command
        let plain = Modifier(rawValue: defaults.string(forKey: "AOMClipboardPlainModifier") ?? "shift") ?? .shift
        if quickModifier != quick { quickModifier = quick == .shift ? .command : quick }
        if plainModifier != plain { plainModifier = plain == .command || plain == quickModifier ? .shift : plain }
        let previews = defaults.bool(forKey: "AOMClipboardNetworkPreviews")
        if networkPreviews != previews { networkPreviews = previews }
        let cards = defaults.bool(forKey: Self.linkCardsKey)
        if linkCards != cards { linkCards = cards }
        let shows = defaults.object(forKey: "AOMClipboardShowInScreenCapture") as? Bool ?? true
        if showInScreenCapture != shows { showInScreenCapture = shows }
        let isCompact = defaults.bool(forKey: "AOMClipboardCompact")
        if compact != isCompact { compact = isCompact }
        let conceals = defaults.object(forKey: Self.concealSecretsKey) as? Bool ?? true
        if concealSecrets != conceals { concealSecrets = conceals }
    }
    func isPlain(_ flags: NSEvent.ModifierFlags) -> Bool { flags.contains(plainModifier.flags) }
    func isQuick(_ flags: NSEvent.ModifierFlags) -> Bool {
        let used = flags.intersection([.command, .option, .control, .shift])
        return used == quickModifier.flags || used == quickModifier.flags.union(plainModifier.flags)
    }
}

@MainActor
final class ClipboardColorEditor: NSObject {
    static let shared = ClipboardColorEditor()
    private var apply: ((String) -> Void)?
    func show(hex: String, apply: @escaping (String) -> Void) {
        self.apply = apply
        let panel = NSColorPanel.shared
        panel.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
        panel.showsAlpha = true
        if let color = Self.color(hex) { panel.color = color }
        panel.setTarget(self); panel.setAction(#selector(changed(_:)))
        panel.makeKeyAndOrderFront(nil)
    }
    @objc private func changed(_ sender: NSColorPanel) {
        if let value = Self.hexString(sender.color) { apply?(value) }
    }
    nonisolated static func hexString(_ input: NSColor) -> String? {
        guard let color = input.usingColorSpace(.sRGB) else { return nil }
        let components = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        return "#" + components.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
    nonisolated static func color(_ hex: String) -> NSColor? {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if [3, 4].contains(value.count) { value = value.map { "\($0)\($0)" }.joined() }
        guard [6, 8].contains(value.count), let number = UInt64(value, radix: 16) else { return nil }
        let alpha = value.count == 8
        let rgb = alpha ? number >> 8 : number
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: alpha ? CGFloat(number & 255) / 255 : 1)
    }
}


// MARK: - Capture visibility

/// Paste keeps its own UI out of screen capture; AOM exposes one switch for that
/// and must honor it for every window the app presents, not only the clipboard.
extension NSWindow {
    /// Windows are always built on the main thread; the nonisolated entry point
    /// lets plain NSObject controllers share the same policy.
    nonisolated func applyCaptureVisibility(visible: Bool) {
        MainActor.assumeIsolated { sharingType = visible ? .readOnly : .none }
    }

    nonisolated func applyCaptureVisibilityPreference() {
        let visible = MainActor.assumeIsolated { ClipboardPreferences.shared.showInScreenCapture }
        applyCaptureVisibility(visible: visible)
    }
}
