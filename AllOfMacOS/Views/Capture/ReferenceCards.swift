import AOMCore
import AppKit
import SwiftUI

// 8.16 (feature spec N03): reference cards. A pin is not only a picture: a
// bit of text, code, a link, a colour or text read from a capture can float
// over other apps too (Pinit, DisplayFloat, Noticky, PixPin, Shottr and
// CleanShot pins). Secrets are never pinned, a link card never loads the
// page, and more than six cards fold into one chip.

/// What a floating card holds.
enum PinnedContent: Equatable {
    case text(String)
    case code(String)
    case link(URL)
    case color(PinnedColor)
    case ocrExcerpt(String)

    var kindTitle: String {
        switch self {
        case .text: return "Text"
        case .code: return "Code"
        case .link: return "Link"
        case .color: return "Color"
        case .ocrExcerpt: return "Text from Capture"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .link: return "link"
        case .color: return "paintpalette"
        case .ocrExcerpt: return "text.viewfinder"
        }
    }

    /// What Copy puts on the clipboard.
    var copyText: String {
        switch self {
        case .text(let text), .code(let text), .ocrExcerpt(let text): return text
        case .link(let url): return url.absoluteString
        case .color(let color): return color.hex
        }
    }

    static let maximumCharacters = 20_000

    /// Whether a card holds only the start of `text`. Never counts further
    /// than a card reaches.
    static func isCut(_ text: String) -> Bool { !text.dropFirst(maximumCharacters).isEmpty }

    /// A card for copied text: a colour value, a single web link, code, or text.
    static func classify(_ raw: String, looksLikeCode: Bool = false) -> PinnedContent? {
        let text = String(raw.prefix(maximumCharacters))
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let color = PinnedColor.parse(trimmed) { return .color(color) }
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
            return .link(url)
        }
        return looksLikeCode ? .code(text) : .text(text)
    }
}

/// A colour shown as HEX, RGB and HSB.
struct PinnedColor: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    private static func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }

    var hex: String { String(format: "#%02X%02X%02X", Self.byte(red), Self.byte(green), Self.byte(blue)) }
    var rgb: String { "rgb(\(Self.byte(red)), \(Self.byte(green)), \(Self.byte(blue)))" }

    var hsb: String {
        let maximum = max(red, green, blue), minimum = min(red, green, blue)
        let delta = maximum - minimum
        var hue = 0.0
        if delta > 0 {
            if maximum == red { hue = (green - blue) / delta }
            else if maximum == green { hue = (blue - red) / delta + 2 }
            else { hue = (red - green) / delta + 4 }
            hue *= 60
            if hue < 0 { hue += 360 }
        }
        let saturation = maximum == 0 ? 0 : delta / maximum
        return "hsb(\(Int(hue.rounded()))°, \(Int((saturation * 100).rounded()))%, \(Int((maximum * 100).rounded()))%)"
    }

    var swatch: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// `#RGB`, `#RRGGBB` (with or without `#`) or `rgb(r, g, b)`.
    static func parse(_ raw: String) -> PinnedColor? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("rgb(") && value.hasSuffix(")") {
            // 9.6.2: each of the three; "255,,0,0" was read as red.
            let parts = value.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            let numbers = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3, numbers.count == 3, numbers.allSatisfy({ (0...255).contains($0) }) else { return nil }
            return PinnedColor(red: Double(numbers[0]) / 255, green: Double(numbers[1]) / 255, blue: Double(numbers[2]) / 255)
        }
        let hasHash = value.hasPrefix("#")
        var digits = hasHash ? String(value.dropFirst()) : value
        // Without "#", only six hex digits mixing letters and numbers count:
        // "abc", "123456" and words such as "facade" are not colours.
        guard digits.allSatisfy(\.isHexDigit), hasHash ? [3, 6].contains(digits.count) : digits.count == 6,
              hasHash || (digits.contains(where: \.isLetter) && digits.contains(where: \.isNumber)) else { return nil }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard let number = Int(digits, radix: 16) else { return nil }
        return PinnedColor(red: Double((number >> 16) & 0xFF) / 255,
                           green: Double((number >> 8) & 0xFF) / 255,
                           blue: Double(number & 0xFF) / 255)
    }
}

// MARK: - Approach chrome (N12)

/// 8.16 (feature spec N12): a floating surface's controls brighten as the
/// pointer nears the edge they sit on, rest dim after two seconds still,
/// and show in full for keyboard and VoiceOver focus. A locked surface shows
/// none. Its status line is never hidden (WCAG 1.4.13: content on hover
/// stays while you read it; Firefox's picture-in-picture and Chromium's
/// overlay controls fade the same way).
enum AOMApproachChrome {
    static let reach: CGFloat = 40
    static let idleDelay: TimeInterval = 2

    enum Level: Equatable { case hidden, minimal, near, full }

    static func level(pointer: CGPoint?, size: CGSize, idle: Bool, focused: Bool, locked: Bool) -> Level {
        if locked { return .hidden }
        if focused { return .full }
        guard let pointer else { return .hidden }
        if idle { return .minimal }
        let edge = min(pointer.x, pointer.y, size.width - pointer.x, size.height - pointer.y)
        return edge <= reach ? .full : .near
    }

    static func opacity(_ level: Level) -> Double {
        switch level {
        case .hidden: return 0
        case .minimal: return 0.3
        case .near: return 0.6
        case .full: return 1
        }
    }
}

/// Tracks how near the pointer is and the 2 s rest with one pending work item,
/// never a repeating timer, so an idle card costs nothing.
///
/// 9.2: told when the controls look different, a few times for a visit. Every
/// move of the pointer drew the card or the pinned picture again and put off
/// the rest with a new work item.
@MainActor
final class AOMApproachTracker: ObservableObject {
    @Published private var near = AOMApproachChrome.Level.hidden
    private var movedAt: TimeInterval = 0
    private var rest: DispatchWorkItem?

    func moved(to point: CGPoint?, in size: CGSize) {
        let next = AOMApproachChrome.level(pointer: point, size: size, idle: false, focused: false, locked: false)
        if near != next { near = next }
        movedAt = ProcessInfo.processInfo.systemUptime
        guard point != nil else { rest?.cancel(); rest = nil; return }
        if rest == nil { restAfter(AOMApproachChrome.idleDelay) }
    }

    private func restAfter(_ delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.rest = nil
            let left = AOMApproachChrome.idleDelay - (ProcessInfo.processInfo.systemUptime - self.movedAt)
            if left > 0.05 { self.restAfter(left) } else if self.near != .hidden { self.near = .minimal }
        }
        rest = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func level(focused: Bool, locked: Bool = false) -> AOMApproachChrome.Level {
        locked ? .hidden : (focused ? .full : near)
    }
}

// MARK: - Cards

@MainActor
final class ReferenceCardController {
    static let shared = ReferenceCardController()
    private init() {}

    /// More than this many cards fold into one chip.
    static let maximumOpen = 6

    private var cards: [UUID: ReferenceCardWindow] = [:]
    private var order: [UUID] = []
    private var chip: NSPanel?
    private(set) var collapsed = false

    var count: Int { cards.count }

    static func shouldCollapse(count: Int) -> Bool { count > maximumOpen }

    /// Pins a clipboard item as a card.
    func pin(entry: ClipboardEntry) {
        let code = ClipboardIntelligence.shared.itemClass(entry) == .code
        guard let text = entry.text, let content = PinnedContent.classify(text, looksLikeCode: code) else {
            GestureHUD.shared.show(title: "Nothing to Pin", detail: "Only text, links, code and colors become cards")
            return
        }
        pin(content, source: entry.sourceName, isClip: true)
        // 9.3.1: Copy on the card gives what the card holds, and that was cut
        // without a word.
        if PinnedContent.isCut(text) {
            GestureHUD.shared.show(title: "Card Shortened", detail: "It holds the first \(PinnedContent.maximumCharacters.formatted()) characters; the clipboard history has them all")
        }
    }

    /// 9.6.2: a card made of a clip follows "Visible in screen capture" as the
    /// clipboard's own windows do.
    private func applySharing(_ window: ReferenceCardWindow) {
        window.sharingType = !window.isClip || ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
    }
    private var preferenceObserver: NSObjectProtocol?

    func pin(_ content: PinnedContent, source: String?, isClip: Bool = false) {
        let id = UUID()
        let window = ReferenceCardWindow(content: content, source: source)
        window.isClip = isClip
        applySharing(window)
        if preferenceObserver == nil {
            preferenceObserver = NotificationCenter.default.addObserver(forName: ClipboardPreferences.changed, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.cards.values.forEach(self.applySharing) } }
            }
        }
        window.onClose = { [weak self] in self?.remove(id) }
        cards[id] = window
        order.append(id)
        window.present(offset: CGFloat(order.count - 1))
        if Self.shouldCollapse(count: cards.count) { collapse() } else { updateChip() }
    }

    func closeAll() {
        for window in Array(cards.values) { window.onClose = nil; window.close() }
        cards.removeAll()
        order.removeAll()
        collapsed = false
        updateChip()
    }

    func collapse() {
        collapsed = true
        for window in cards.values { window.orderOut(nil) }
        updateChip()
    }

    func expand() {
        collapsed = false
        for id in order { cards[id]?.orderFrontRegardless() }
        updateChip()
    }

    private func remove(_ id: UUID) {
        cards.removeValue(forKey: id)
        order.removeAll { $0 == id }
        if cards.isEmpty { collapsed = false }
        updateChip()
    }

    /// The chip shows while more than six cards are open: their count, and
    /// Show or Hide, and Close All.
    private func updateChip() {
        guard Self.shouldCollapse(count: cards.count) else {
            chip?.orderOut(nil)
            return
        }
        let panel = chip ?? makeChip()
        let wasVisible = panel.isVisible
        (panel.contentView as? NSHostingView<ReferenceCardChip>)?.rootView =
            ReferenceCardChip(count: cards.count, collapsed: collapsed)
        panel.setContentSize((panel.contentView?.fittingSize) ?? NSSize(width: 220, height: 44))
        // 9.3.1: only when it appears; Hide, Show and each new card took it
        // back to the corner from where it had been moved.
        if !wasVisible, let screen = NSScreen.underPointer ?? NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 20, y: visible.minY + 20))
        }
        panel.orderFrontRegardless()
    }

    private func makeChip() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let hosting = NSHostingView(rootView: ReferenceCardChip(count: cards.count, collapsed: collapsed))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        chip = panel
        return panel
    }
}

struct ReferenceCardChip: View {
    let count: Int
    let collapsed: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "rectangle.stack").accessibilityHidden(true)
            Text("\(count) cards").aomText(AOMFont.headline, AOMColor.text)
            Button(collapsed ? "Show" : "Hide") {
                collapsed ? ReferenceCardController.shared.expand() : ReferenceCardController.shared.collapse()
            }
            Button("Close All") { ReferenceCardController.shared.closeAll() }
        }
        .aomButtonDefaults()
        .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x2)
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(count) reference cards, \(collapsed ? "hidden" : "shown")")
    }
}

private final class ReferenceCardWindow: NSPanel {
    var onClose: (() -> Void)?
    var isClip = false

    init(content: PinnedContent, source: String?) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: ReferenceCardView.width, height: 160),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 200, height: 96)
        setAccessibilityLabel("\(content.kindTitle) card")
        let view = ReferenceCardView(content: content, source: source, onClose: { [weak self] in self?.closeCard() })
        let hosting = NSHostingView(rootView: view)
        contentView = hosting
        let fitting = hosting.fittingSize
        setContentSize(NSSize(width: ReferenceCardView.width, height: min(ReferenceCardView.maximumHeight, max(96, fitting.height))))
    }

    override var canBecomeKey: Bool { true }

    func present(offset: CGFloat) {
        if let screen = NSScreen.underPointer {
            let visible = screen.visibleFrame
            setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2 + offset * 24,
                                   y: visible.midY - frame.height / 2 - offset * 24))
        }
        orderFrontRegardless()
    }

    func closeCard() {
        orderOut(nil)
        let handler = onClose
        onClose = nil
        handler?()
    }

    override func cancelOperation(_ sender: Any?) { closeCard() }
}

/// The card: a header with the kind and where it came from (always shown),
/// the content, and Copy and Close that follow the pointer (N12).
struct ReferenceCardView: View {
    static let width: CGFloat = 320
    static let maximumHeight: CGFloat = 420

    let content: PinnedContent
    let source: String?
    let onClose: () -> Void
    @StateObject private var approach = AOMApproachTracker()
    @State private var size: CGSize = .zero
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.aomReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var level: AOMApproachChrome.Level {
        approach.level(focused: focused || voiceOver)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            header
            contentBody(content)
        }
        .padding(AOMSpace.x3)
        .frame(width: Self.width, alignment: .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
            if reduceTransparency { shape.fill(AOMColor.overlaySurface) } else { shape.fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous).strokeBorder(AOMColor.chromeRim, lineWidth: 0.5))
        .background(GeometryReader { proxy in Color.clear.onAppear { size = proxy.size }.onChange(of: proxy.size) { _, new in size = new } })
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): approach.moved(to: point, in: size)
            case .ended: approach.moved(to: nil, in: size)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(content.kindTitle) card\(source.map { ", from \($0)" } ?? "")")
        .accessibilityAction(named: "Copy") { copy(content.copyText) }
        .accessibilityAction(named: "Close", onClose)
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: content.symbol).foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
            Text(source.map { "\(content.kindTitle) · \($0)" } ?? content.kindTitle)
                .aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
            Spacer(minLength: AOMSpace.x2)
            HStack(spacing: AOMSpace.x1) {
                AOMIconButton("doc.on.doc", label: "Copy") { copy(content.copyText) }
                AOMIconButton("xmark", label: "Close", action: onClose)
            }
            .opacity(AOMApproachChrome.opacity(level))
            .allowsHitTesting(level != .hidden)
            .animation(reduceMotion ? nil : AOMMotion.quick, value: level)
        }
    }

    @ViewBuilder
    private func contentBody(_ content: PinnedContent) -> some View {
        switch content {
        case .text(let text), .ocrExcerpt(let text):
            ScrollView {
                Text(text).aomText(AOMFont.body, AOMColor.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Self.maximumHeight - 80)
            .fixedSize(horizontal: false, vertical: true)
        case .code(let text):
            ScrollView([.vertical, .horizontal]) {
                Text(text).aomText(AOMFont.mono, AOMColor.text).textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(AOMSpace.x2)
            .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .frame(maxHeight: Self.maximumHeight - 80)
            .fixedSize(horizontal: false, vertical: true)
        case .link(let url):
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(url.host ?? url.absoluteString).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                Text(url.absoluteString).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(3).textSelection(.enabled)
                HStack {
                    Text("The page is not loaded until you open it.").aomText(AOMFont.caption, AOMColor.textGuide)
                    Spacer()
                    Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(AOMSoftButtonStyle())
                }
            }
        case .color(let color):
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(color.swatch)
                    .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(AOMColor.chromeRim, lineWidth: 1))
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    colorRow("HEX", color.hex)
                    colorRow("RGB", color.rgb)
                    colorRow("HSB", color.hsb)
                }
            }
        }
    }

    private func colorRow(_ name: String, _ value: String) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text(name).aomText(AOMFont.caption, AOMColor.textGuide).frame(width: 34, alignment: .leading)
            Text(value).aomText(AOMFont.mono, AOMColor.text).textSelection(.enabled)
            Spacer(minLength: 0)
            Button { copy(value) } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help("Copy \(name)")
                .accessibilityLabel("Copy \(name) \(value)")
        }
    }

    private func copy(_ text: String) {
        AOMPlainText.write(text)
        GestureHUD.shared.show(title: "Copied", detail: String(text.prefix(40)))
    }
}
