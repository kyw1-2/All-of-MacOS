import AppKit
import SwiftUI
import WebKit

/// UI preferences live outside the encrypted archive; old Settings payloads
/// continue decoding without introducing required Codable keys.
@MainActor
public final class ClipboardPreferences: ObservableObject {
    public static let shared = ClipboardPreferences()
    private let defaults: UserDefaults
    public enum Modifier: String, CaseIterable, Identifiable {
        case command, option, control, shift
        public var symbol: String { switch self { case .command: return "⌘"; case .option: return "⌥"; case .control: return "⌃"; case .shift: return "⇧" } }
        public var eventModifiers: EventModifiers { switch self { case .command: return .command; case .option: return .option; case .control: return .control; case .shift: return .shift } }
        public var flags: NSEvent.ModifierFlags { switch self { case .command: return .command; case .option: return .option; case .control: return .control; case .shift: return .shift } }
    }
    @Published public var quickModifier: Modifier { didSet { defaults.set(quickModifier.rawValue, forKey: "AOMClipboardQuickModifier"); if quickModifier == plainModifier { plainModifier = .shift } } }
    @Published public var plainModifier: Modifier { didSet { defaults.set(plainModifier.rawValue, forKey: "AOMClipboardPlainModifier") } }
    @Published public var networkPreviews: Bool {
        didSet {
            defaults.set(networkPreviews, forKey: "AOMClipboardNetworkPreviews")
            if !networkPreviews { ClipboardLinkMetadataStore.shared.removeAll() }
        }
    }
    /// Link cards look pages up for their title, site name and image (parity
    /// gap P03). Off by default, and effective only while `networkPreviews`
    /// is on too; turning either off forgets everything fetched.
    @Published public var linkCards: Bool {
        didSet {
            defaults.set(linkCards, forKey: Self.linkCardsKey)
            if !linkCards { ClipboardLinkMetadataStore.shared.removeAll() }
        }
    }
    public static let linkCardsKey = "AOMClipboardLinkCards"
    @Published public var showInScreenCapture: Bool { didSet { defaults.set(showInScreenCapture, forKey: "AOMClipboardShowInScreenCapture"); NotificationCenter.default.post(name: Self.changed, object: nil) } }
    /// 9.16.0: every list says what an item is, not what it says, until it is
    /// turned off. Off by default, and nothing but the person turns it on.
    @Published public var hidesContents: Bool {
        didSet {
            shownContents = nil
            if defaults.bool(forKey: Self.hidesContentsKey) != hidesContents { defaults.set(hidesContents, forKey: Self.hidesContentsKey) }
        }
    }
    public static let hidesContentsKey = "AOMClipboardHidesContents"
    /// The one that was asked for while the others stay hidden. Not stored.
    @Published public private(set) var shownContents: UUID?
    public func hides(_ id: UUID) -> Bool { hidesContents && shownContents != id }
    public func show(_ id: UUID?) { if shownContents != id { shownContents = id } }
    @Published public var compact: Bool { didSet { defaults.set(compact, forKey: "AOMClipboardCompact"); NotificationCenter.default.post(name: Self.changed, object: nil) } }
    public static let changed = Notification.Name("AOMClipboardPresentationChanged")
    private var settingsObserver: NSObjectProtocol?
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        quickModifier = Modifier(rawValue: defaults.string(forKey: "AOMClipboardQuickModifier") ?? "command") ?? .command
        plainModifier = Modifier(rawValue: defaults.string(forKey: "AOMClipboardPlainModifier") ?? "shift") ?? .shift
        networkPreviews = defaults.bool(forKey: "AOMClipboardNetworkPreviews")
        linkCards = defaults.bool(forKey: Self.linkCardsKey)
        showInScreenCapture = defaults.object(forKey: "AOMClipboardShowInScreenCapture") as? Bool ?? true
        compact = defaults.bool(forKey: "AOMClipboardCompact")
        hidesContents = defaults.bool(forKey: Self.hidesContentsKey)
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
    public func reloadFromDefaults() {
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
        let hides = defaults.bool(forKey: Self.hidesContentsKey)
        if hidesContents != hides { hidesContents = hides }
    }
    public func isPlain(_ flags: NSEvent.ModifierFlags) -> Bool { flags.contains(plainModifier.flags) }
    public func isQuick(_ flags: NSEvent.ModifierFlags) -> Bool {
        let used = flags.intersection([.command, .option, .control, .shift])
        return used == quickModifier.flags || used == quickModifier.flags.union(plainModifier.flags)
    }
}

@MainActor
public final class ClipboardColorEditor: NSObject {
    public static let shared = ClipboardColorEditor()
    private var apply: ((String) -> Void)?
    /// The colour chosen last and not written yet.
    private var pending: String?
    private var closing: NSObjectProtocol?

    public func show(hex: String, apply: @escaping (String) -> Void) {
        finish()
        let panel = NSColorPanel.shared
        panel.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
        panel.showsAlpha = true
        if let color = Self.color(hex) { panel.color = color }
        self.apply = apply
        panel.setTarget(self); panel.setAction(#selector(changed(_:)))
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        AOMOverlayActivation.present(panel)
    }

    /// 9.3.1: macOS has one colour panel for every app window. It went on
    /// writing to the item it was opened for, so a colour picked later for a
    /// drawing or a background changed that item as well.
    private func finish() {
        write()
        apply = nil
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
    }

    /// A drag round the wheel sends dozens a second, and each was an edit of
    /// the history of its own.
    @objc private func changed(_ sender: NSColorPanel) {
        guard let value = Self.hexString(sender.color) else { return }
        let isWaiting = pending != nil
        pending = value
        guard !isWaiting else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in MainActor.assumeIsolated { self?.write() } }
    }

    private func write() {
        guard let value = pending else { return }
        pending = nil
        apply?(value)
    }
    public nonisolated static func hexString(_ input: NSColor) -> String? {
        guard let color = input.usingColorSpace(.sRGB) else { return nil }
        let components = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        return "#" + components.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
    /// A standalone CSS rgb() literal with three 8-bit channels; the
    /// original clipboard contents are left unchanged.
    public nonisolated static func rgbColor(_ text: String) -> NSColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 40, trimmed.lowercased().hasPrefix("rgb("),
              trimmed.hasSuffix(")") else { return nil }
        let parts = trimmed.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
        let channels = parts.compactMap { part -> CGFloat? in
            let token = part.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = UInt8(token) else { return nil }
            return CGFloat(number) / 255
        }
        guard parts.count == 3, channels.count == 3 else { return nil }
        return NSColor(srgbRed: channels[0], green: channels[1], blue: channels[2], alpha: 1)
    }

    public nonisolated static func color(_ hex: String) -> NSColor? {
        if let rgb = rgbColor(hex) { return rgb }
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
    public nonisolated func applyCaptureVisibility(visible: Bool) {
        MainActor.assumeIsolated { sharingType = visible ? .readOnly : .none }
    }

    public nonisolated func applyCaptureVisibilityPreference() {
        let visible = MainActor.assumeIsolated { ClipboardPreferences.shared.showInScreenCapture }
        applyCaptureVisibility(visible: visible)
    }
}
