import AOMCore
import AppKit
import SwiftUI

// Feature surfaces (3.3.3 integration): the pieces the Clipboard, Capture,
// Insights and Settings views share on top of AOMComponents.swift, plus the
// few named sizes and colours those surfaces need that the shared scale in
// AOMTokens.swift does not cover. Everything else in those views uses the
// tokens directly.
//
//   AOMFilterChip        the AOMScopeBar chip look, for chips that also need a
//                        context menu, a drop target, an app icon or a clear ✕
//   aomInPanelCapsule()  a message capsule inside chrome that is already glass
//   aomMediaBadge()      a small label on top of a picture or a colour swatch

// MARK: - Feature sizes

enum AOMFeatureSize {
    /// Filter and scope chips: one small control plus its 1 pt edge, 22 pt.
    static let chip: CGFloat = 22
    /// Pinboard and filter dots inside chips.
    static let chipDot: CGFloat = 8
    /// App icons inside chips.
    static let chipIcon: CGFloat = 16
    /// Colour swatches people pick from (pinboard colours, annotation colours).
    static let swatch: CGFloat = 20
    /// The outline that marks the selected swatch.
    static let swatchRing: CGFloat = 2
    /// Usage bars in lists (Insights › Most used): 6 pt, readable beside 13 pt text.
    static let meter: CGFloat = 6
    /// Finder file icons in previews and cards.
    static let fileIcon: CGFloat = 48
    static let fileIconLarge: CGFloat = 64
    /// Fixed-width sheets: a name and a colour; a short text or form.
    static let sheetCompact: CGFloat = 420
    static let sheetStandard: CGFloat = 500
    /// Shortcut recorder buttons keep one width while their label changes.
    static let recorderMinWidth: CGFloat = 150
    /// A short multi-line field inside a card (a list of bundle IDs).
    static let textEditorShort: CGFloat = 90
    /// A sheet that shows code or configuration (MCP connection snippets).
    static let sheetWide: CGFloat = 520
    /// Code snippets in a sheet: one command line, or a JSON block.
    static let snippetShort: CGFloat = 70
    static let snippetTall: CGFloat = 170
    /// The Paste Stack panel's column (Paste's PasteStack.storyboard width).
    static let stackPanelWidth: CGFloat = 264
    /// Editor bars (Annotate, recording editor): the window's traffic lights
    /// sit in the bar, so its first item starts after them.
    static let trafficLightsInset: CGFloat = 68
    /// Capsule buttons and controls in editor bars.
    static let barButtonWidth: CGFloat = 38
    static let barControlHeight: CGFloat = 32
    /// Colour dots in a palette row.
    static let swatchSmall: CGFloat = 16
    /// Tool and format popovers (Annotate › More Tool Options).
    static let toolPopoverWidth: CGFloat = 300
    /// Annotate › Text › Format: wide enough for "Background" beside its menu.
    static let formatPopoverWidth: CGFloat = 340
    /// Fixed widths for pickers in the editor bars, so the bar doesn't shift
    /// when a selection's name changes length.
    static let barPickerNarrow: CGFloat = 80
    static let barPicker: CGFloat = 110
    static let barPickerWide: CGFloat = 140
    /// Sliders in the editor bars.
    static let sliderShort: CGFloat = 70
    static let sliderStandard: CGFloat = 90
    static let sliderWide: CGFloat = 110
    /// The value label beside a bar slider ("100%", "12 pt").
    static let sliderValue: CGFloat = 36
    /// The clipboard shelf's search field and the strip of filter tokens in it.
    static let shelfSearchField: ClosedRange<CGFloat> = 160...400
    static let shelfTokenStrip: CGFloat = 190
    /// The shelf's Filters popover.
    static let shelfFilterPopover = CGSize(width: 440, height: 470)
    /// The recording editor window: fixed width, height follows the screen.
    static let recordingEditorWidth: CGFloat = 720
    static let recordingEditorHeight: ClosedRange<CGFloat> = 480...820
    static let recordingEditorScreenMargin: CGFloat = 120
    /// The video preview at the top of the recording editor.
    static let videoPreviewHeight: CGFloat = 260
    /// Slider rows in editor sections: the title column and the value column.
    static let editorRowTitle: CGFloat = 150
    static let editorRowValue: CGFloat = 64
    /// Numeric fields in an editor row (time, duration).
    static let numberField: CGFloat = 70
    /// Key pickers in Settings (Hyper key source, remap from / to).
    static let keyPicker: CGFloat = 190
    /// Quick Access: the Copy / Save pills and the inset of the hover controls
    /// (the capture overlay's hit areas; keep these exact).
    static let quickAccessPill: CGFloat = 110
    static let quickAccessPillCompact: CGFloat = 70
    static let quickAccessInset: CGFloat = 7
    static let quickAccessInsetCompact: CGFloat = 5
    /// Capture history: the search field and the strip of filters beside it.
    static let historySearchField: CGFloat = 190
    static let historyFilterStrip: CGFloat = 470
    /// The ⌘K palette's height (the width is `AOMSize.paletteWidth`).
    static let paletteHeight: CGFloat = 480
    /// The window switcher's thumbnails.
    static let switcherThumbnail = CGSize(width: 176, height: 112)
    /// The Copy Text HUD.
    static let textHUDWidth: CGFloat = 380
    /// The Live Touch Visualizer in the diagnostics drawer: under the console, or alone.
    static let touchVisualizer: CGFloat = 180
    static let touchVisualizerTall: CGFloat = 240
    /// The recognised-text editor window's text area.
    static let textEditorMin = CGSize(width: 360, height: 200)
    /// The window picker sheet and its thumbnails.
    static let windowPickerMin = CGSize(width: 520, height: 360)
    static let windowPickerThumbnail: CGFloat = 96
    /// The welcome overlay.
    static let welcomeWidth: CGFloat = 580
    /// Small round badges on a capture thumbnail (Video, Pinned).
    static let thumbnailBadge: CGFloat = 20
}

// MARK: - Feature colours

enum AOMFeatureColor {
    /// Search matches inside images and text: the system find highlight.
    static let findHighlight = Color(nsColor: .findHighlightColor)
    /// Dims a picture around a selected region (c.4 media overlays: 35% black).
    static let mediaDim = Color.black.opacity(0.35)
    /// Labels drawn straight on a picture or a colour swatch.
    static let onMedia = Color.white
    /// The soft shadow that keeps `onMedia` labels readable on light media.
    static let onMediaShadow = Color.black.opacity(0.2)
    /// Copied rich text keeps its own colours, so previews of it sit on a
    /// white page in both appearances, as the source app showed it.
    static let documentPage = Color.white

    /// Round icon buttons over media (Quick Access, pinned screenshots): dark
    /// plates with a light edge, readable on any picture.
    static func mediaControl(pressed: Bool, hovering: Bool) -> Color {
        Color.black.opacity(pressed ? 0.75 : hovering ? 0.66 : 0.5)
    }
    static func mediaControlEdge(hovering: Bool) -> Color { Color.white.opacity(hovering ? 0.35 : 0.15) }
    /// Text buttons over media: light pills with dark text.
    static func mediaPill(pressed: Bool, hovering: Bool) -> Color {
        Color.white.opacity(pressed ? 0.70 : hovering ? 1 : 0.90)
    }
    static func mediaPillEdge(hovering: Bool) -> Color { Color.white.opacity(hovering ? 0.8 : 0.25) }
    static let mediaPillText = Color.black.opacity(0.85)
    /// The curtain over a capture while its hover controls show.
    static let mediaCurtain = Color.black.opacity(0.46)
    /// A pinned screenshot's optional border and shadow (the person's pin options).
    static let pinBorder = Color.primary.opacity(0.28)
    static let pinShadow = Color.black.opacity(0.32)
}

// MARK: - Filter chip

/// One filter choice as a quiet capsule, drawn like the `AOMScopeBar` chips:
/// the selected chip carries the accent wash and label, the others are
/// secondary and show a hover wash. Use it where a chip needs something
/// scope-bar items can't carry: a context menu, a drop target, an app icon or
/// a clear ✕. `filled` gives resting chips a track fill, so a grid of chips
/// (or chips on chrome) still reads as buttons.
struct AOMFilterChip: View {
    let title: String
    var symbol: String?
    var appIcon: NSImage?
    var dot: Color?
    var count: Int?
    let selected: Bool
    var filled: Bool
    /// The selected chip shows an ✕ (choosing it again clears the filter).
    var showsClear: Bool
    /// Full width in a grid cell.
    var expands: Bool
    var help: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    init(_ title: String, symbol: String? = nil, appIcon: NSImage? = nil, dot: Color? = nil, count: Int? = nil,
         selected: Bool, filled: Bool = false, showsClear: Bool = false, expands: Bool = false,
         help: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.appIcon = appIcon
        self.dot = dot
        self.count = count
        self.selected = selected
        self.filled = filled
        self.showsClear = showsClear
        self.expands = expands
        self.help = help
        self.action = action
    }

    /// Increase Contrast and Differentiate Without Color outline the selected
    /// chip, so selection is not carried by a tint alone.
    private var outlined: Bool { selected && (contrast == .increased || differentiateWithoutColor) }

    private var restingFill: Color {
        if hovering { return AOMColor.surfaceHover }
        return filled ? AOMColor.surface : AOMColor.track
    }

    var body: some View {
        let onAccentText = AOMColor.onAccent(Color.accentColor)
        Button(action: action) {
            HStack(spacing: AOMSpace.x1) {
                if let dot {
                    Circle().fill(selected ? onAccentText : dot).frame(width: AOMFeatureSize.chipDot, height: AOMFeatureSize.chipDot)
                } else if let appIcon {
                    Image(nsImage: appIcon).resizable().scaledToFit()
                        .frame(width: AOMFeatureSize.chipIcon, height: AOMFeatureSize.chipIcon)
                        .accessibilityHidden(true)
                } else if let symbol {
                    Image(systemName: symbol).imageScale(.small)
                }
                Text(title).lineLimit(1)
                if let count {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(selected ? onAccentText.opacity(0.85) : AOMColor.textSecondary)
                }
                if showsClear && selected {
                    Image(systemName: "xmark").imageScale(.small).accessibilityHidden(true)
                }
            }
            .font(AOMFont.callout.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? onAccentText : (hovering ? AOMColor.text : AOMColor.textSecondary))
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(height: AOMFeatureSize.chip)
            .background {
                if selected {
                    Capsule().fill(Color.accentColor)
                } else {
                    Capsule().fill(restingFill)
                }
            }
            .overlay {
                if outlined { Capsule().strokeBorder(Color.primary, lineWidth: 1.2) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help ?? title)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .aomAnimation(.quick, value: selected)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }
}

// MARK: - Empty row inside a card

// MARK: - Described setting row

/// A setting row with a description under its title, as System Settings
/// draws one: 40 pt with a description, the control trailing at small size.
/// Geometry matches `AOMSettingRow` (symbol column, insets, top divider).
struct AOMInlineSettingRow<Control: View>: View {
    let title: String
    var detail: String
    var symbol: String?
    @ViewBuilder var control: Control

    init(_ title: String, detail: String, symbol: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(AOMFont.callout)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text).lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x3)
            control
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: detail.isEmpty ? AOMSize.rowStandard : AOMSize.rowDetail)
        .overlay(alignment: .top) {
            AOMRowDivider(inset: symbol == nil ? AOMSpace.rowInset : AOMSpace.rowSymbolInset)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Card group on glass

/// A titled card of rows for content on glass (popovers, the welcome
/// overlay): the `AOMSection` look without its first-divider cover, which is
/// drawn past the card's rounded top corners and shows on glass. The first
/// row passes `showsDivider: false` instead.
struct AOMCardGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let title { AOMSectionTitle(title) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .aomCard(padding: 0)
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.rowInset)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - App-wide appearance (7.24)

/// 7.24 (menu bar spec §4.1, P0): Settings › Appearance used to style only
/// the main and Settings windows; the menu bar panel, the launcher, Quick
/// Entry, the Drop Shelf and the menu bar strip followed the system, so a
/// Mac in Light with AOM set to Dark showed a white panel under a dark
/// window. The choice now sets the whole app's appearance (nil = System);
/// a launcher theme with its own scheme still overrides it on its panel.
@MainActor
enum AOMAppAppearance {
    static func appearance(for choice: String) -> NSAppearance? {
        switch choice {
        case "dark": return NSAppearance(named: .darkAqua)
        case "light": return NSAppearance(named: .aqua)
        default: return nil
        }
    }

    static func apply(defaults: UserDefaults = .standard) {
        let wanted = appearance(for: defaults.string(forKey: "AOMAppearance") ?? "system")
        if NSApp.appearance?.name != wanted?.name { NSApp.appearance = wanted }
    }

    private static var observer: NSObjectProtocol?

    /// Applies now and on every change of the setting.
    static func start() {
        apply()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { apply() }
        }
    }
}

// MARK: - Preview hooks

/// Isolated UI previews (`--aom-ui-preview`) can show floating panels and
/// editor windows in the appearance under review. `AOMAppearance` styles the
/// main and Settings windows only; panels follow the system. With
/// `--aom-preview-panel-appearance` the whole preview app follows
/// `AOMAppearance` instead. Real launches never take this path.
enum AOMFeaturePreview {
    @MainActor static func applyPanelAppearance() {
        // 7.24: every launch follows the setting now (AOMAppAppearance).
        AOMAppAppearance.apply()
    }
}

// MARK: - Capsules and badges on chrome and media

extension View {
    /// A message capsule floating inside chrome that is already glass (the
    /// clipboard shelf, Quick Access, HUDs): an opaque raised capsule with a
    /// hairline, so glass never sits on glass (c.4).
    func aomInPanelCapsule() -> some View { modifier(AOMInPanelCapsule()) }

    /// A small label on top of a picture or a colour swatch (image size, a
    /// quick-paste number): an opaque raised plate with a hairline, cheaper
    /// to draw than a material in a scrolling shelf and readable on any media.
    func aomMediaBadge(radius: CGFloat = AOMRadius.keycap) -> some View { modifier(AOMMediaBadge(radius: radius)) }
}

private struct AOMInPanelCapsule: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(AOMColor.raised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline,
                                       lineWidth: contrast == .increased ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
            .aomElevation(.raised)
    }
}

private struct AOMMediaBadge: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .foregroundStyle(AOMColor.text)
            .background(AOMColor.raised, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline,
                                   lineWidth: contrast == .increased ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Dynamic Color & Warm Neutral Palette

/// The launcher, menu bar and paste "craft" surfaces: ink and fills tuned to
/// stay readable over glass. 7.32.2 (design-system audit): the canvas and
/// card surface were copies of `AOMColor.canvas` / `.surface` and are gone
/// (the card now also takes the Increase Contrast surface); colours are made
/// with the one dynamic-colour helper, `Color.aomDynamic`.
enum AOMCraftColor {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color.aomDynamic(light: light, dark: dark)
    }

    /// 80ms 호버 필 전환용 (확대/이동 금지)
    static let rowHover = dynamic(
        light: NSColor.black.withAlphaComponent(0.045),
        dark:  NSColor.white.withAlphaComponent(0.065)
    )

    static let hairline = dynamic(
        light: NSColor.black.withAlphaComponent(0.08),
        dark:  NSColor.white.withAlphaComponent(0.09)
    )

    /// 7.54: a floating panel's rim, now that it has no window shadow — a
    /// little firmer than a hairline so the edge holds on any wallpaper.
    static let panelRim = dynamic(
        light: NSColor.black.withAlphaComponent(0.16),
        dark:  NSColor.white.withAlphaComponent(0.14)
    )

    static let specularEdge = dynamic(
        light: NSColor.white.withAlphaComponent(0.55),
        dark:  NSColor.white.withAlphaComponent(0.14)
    )

    // 7.0 launcher ink: text over the frosted launcher stays readable on any
    // wallpaper. The system's tertiary label is ~26 % black in light mode,
    // too faint over glass; these hold ≥ 4.5:1 (primary, secondary) and
    // ≥ 3:1 (tertiary) on the launcher base below.
    static let ink = dynamic(light: NSColor.black.withAlphaComponent(0.88), dark: NSColor.white.withAlphaComponent(0.94))
    static let inkSecondary = dynamic(light: NSColor.black.withAlphaComponent(0.64), dark: NSColor.white.withAlphaComponent(0.68))
    static let inkTertiary = dynamic(light: NSColor.black.withAlphaComponent(0.50), dark: NSColor.white.withAlphaComponent(0.50))

    /// The launcher's own surface under its content, fully opaque.
    static let launcherBaseOpaque = dynamic(
        light: NSColor(srgbRed: 0.984, green: 0.980, blue: 0.973, alpha: 1),
        dark:  NSColor(srgbRed: 0.110, green: 0.110, blue: 0.122, alpha: 1)
    )
    /// Raycast's neutral selection: a quiet fill, the text keeps its colours.
    static let selection = dynamic(light: NSColor.black.withAlphaComponent(0.075), dark: NSColor.white.withAlphaComponent(0.11))
    static let selectionEdge = dynamic(light: NSColor.black.withAlphaComponent(0.06), dark: NSColor.white.withAlphaComponent(0.08))
    /// Wells inside the launcher: the footer, code blocks, the question chip.
    static let well = dynamic(light: NSColor.black.withAlphaComponent(0.035), dark: NSColor.white.withAlphaComponent(0.05))
    static let codeWell = dynamic(
        light: NSColor(srgbRed: 0.949, green: 0.945, blue: 0.937, alpha: 1),
        dark:  NSColor(srgbRed: 0.078, green: 0.078, blue: 0.086, alpha: 1)
    )

    static let overdriveAmber = Color(nsColor: NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1))  // #F59E0B
    static let overdriveHot   = Color(nsColor: NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 1))  // #EF4444
}

// MARK: - AOM Corner Radii

enum AOMCraftRadius {
    static let launcherPanel: CGFloat = 26
    static let floatingPanel: CGFloat = 18
    static let actionPopover: CGFloat = 16
    static let row: CGFloat = 10
    static let control: CGFloat = 8
    static let keycap: CGFloat = 5
}

// MARK: - Event-Based Motion (Reduce Motion Aware)

enum AOMCraftMotion {
    static let hoverFill  = Animation.easeOut(duration: 0.08)
    static let stackPush  = Animation.snappy(duration: 0.18, extraBounce: 0)
    static let inlineFold = Animation.smooth(duration: 0.22)
    static let crossfade  = Animation.easeOut(duration: 0.10)

    static func resolve(_ curve: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : curve
    }
}

// MARK: - Strict 2-Layer Surface Modifiers

struct AOMFloatingGlassModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if reduceTransparency || contrast == .increased {
                content
                    .background(AOMColor.surface, in: shape)
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            } else if #available(macOS 26, *) {
                // 7.54: the panel has no window shadow (it outlined the
                // window's rectangle), so a hairline rim gives the edge.
                content
                    .glassEffect(.regular, in: shape)
                    .overlay(shape.strokeBorder(AOMCraftColor.panelRim, lineWidth: 0.5))
                    .overlay(shape.inset(by: 0.5).strokeBorder(AOMCraftColor.specularEdge, lineWidth: 0.5))
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(AOMCraftColor.panelRim, lineWidth: 0.5))
                    .overlay(shape.inset(by: 0.5).strokeBorder(AOMCraftColor.specularEdge, lineWidth: 0.5))
            }
        }
    }
}

private struct AOMLauncherSelectionKey: EnvironmentKey {
    static let defaultValue: Color = AOMCraftColor.selection
}

private struct AOMLauncherOpaqueBaseKey: EnvironmentKey {
    static let defaultValue: Color = AOMCraftColor.launcherBaseOpaque
}

extension EnvironmentValues {
    /// 7.8: the selected row's fill in the launcher's theme.
    var aomLauncherSelection: Color {
        get { self[AOMLauncherSelectionKey.self] }
        set { self[AOMLauncherSelectionKey.self] = newValue }
    }

    /// 7.8: the theme's colour, opaque (the Actions panel over the list).
    var aomLauncherOpaqueBase: Color {
        get { self[AOMLauncherOpaqueBaseKey.self] }
        set { self[AOMLauncherOpaqueBaseKey.self] = newValue }
    }
}

/// 본문 불투명 카드 (유리 광택 및 호버 확대 금지)
struct AOMContentSurfaceModifier: ViewModifier {
    let radius: CGFloat
    let padding: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            .background(AOMColor.surface, in: shape)
            .overlay(
                shape.strokeBorder(
                    contrast == .increased ? Color(nsColor: .separatorColor) : AOMCraftColor.hairline,
                    lineWidth: contrast == .increased ? 1 : 0.5
                )
            )
    }
}

/// 호버 시 80ms 배경 필만 전환 (확대/이동 절대 금지)
struct AOMCalmHoverModifier: ViewModifier {
    let radius: CGFloat
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isHovered ? AOMCraftColor.rowHover : Color.clear)
            )
            .animation(AOMCraftMotion.resolve(AOMCraftMotion.hoverFill, reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// Defers constructing content once. Measure frame timing in the host app.
struct AOMProgressiveHydration<Placeholder: View, Content: View>: View {
    @State private var hydrated = false
    let placeholder: () -> Placeholder
    let content: () -> Content

    init(@ViewBuilder placeholder: @escaping () -> Placeholder,
         @ViewBuilder content: @escaping () -> Content) {
        self.placeholder = placeholder
        self.content = content
    }

    var body: some View {
        Group {
            if hydrated {
                content()
            } else {
                placeholder()
            }
        }
        .task {
            guard !hydrated else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            hydrated = true
        }
    }
}

extension View {
    func aomFloatingGlass(radius: CGFloat = AOMCraftRadius.floatingPanel) -> some View {
        modifier(AOMFloatingGlassModifier(radius: radius))
    }

    func aomContentCard(radius: CGFloat = AOMRadius.card, padding: CGFloat = 12) -> some View {
        modifier(AOMContentSurfaceModifier(radius: radius, padding: padding))
    }

    func aomCalmHover(radius: CGFloat = AOMCraftRadius.row) -> some View {
        modifier(AOMCalmHoverModifier(radius: radius))
    }
}

/// 7.0: what a page shows for the one frame before it is built — the
/// header and two cards as quiet wells (no shimmer, nothing moves).
struct AOMPageSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMCraftColor.well).frame(width: 220, height: 22)
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMCraftColor.well).frame(height: 120)
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMCraftColor.well).frame(height: 220)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// 통일된 키캡 컴포넌트 (⌃⌥⇧⌘ 순서)
struct AOMCraftKeycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded).weight(.medium))
            .monospacedDigit()
            .foregroundStyle(AOMCraftColor.inkSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: AOMCraftRadius.keycap, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AOMCraftRadius.keycap, style: .continuous)
                    .strokeBorder(AOMCraftColor.hairline, lineWidth: 0.5)
            )
    }
}

/// Configure only the enclosing scroll surface. Reapply when SwiftUI changes
/// scroller visibility. Content, wheel events and momentum remain native, and
/// "Show scroll bars: Always" keeps the system's scrollers (`AOMScrollBars`).
/// 7.56 (audit, 2026-12-14): placed inside the scroll view's content, it
/// styles that scroll view only. It also searched beside itself for any
/// scroll view, and outside a scroll view it styled a neighbouring one.
struct NativeScrollChrome: NSViewRepresentable {
    enum Mode: Equatable { case hidden, overlay }
    var mode: Mode
    init(_ mode: Mode) { self.mode = mode }
    func makeNSView(context: Context) -> ScrollChromeView { ScrollChromeView(mode: mode) }
    func updateNSView(_ view: ScrollChromeView, context: Context) {
        guard view.mode != mode else { return }
        view.mode = mode
        view.attach()
    }

    final class ScrollChromeView: NSView {
        var mode: Mode
        private weak var scrollView: NSScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var applying = false
        private var attachScheduled = false
        init(mode: Mode) { self.mode = mode; super.init(frame: .zero) }
        required init?(coder: NSCoder) { return nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attach() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        // Layout runs on every scroll frame of a lazy stack; only look for the
        // scroll view until it has been found (it never changes afterwards).
        override func layout() { super.layout(); if scrollView == nil { attach() } }
        func attach() {
            guard window != nil else { observations.removeAll(); scrollView = nil; return }
            guard !attachScheduled else { return }
            attachScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.attachScheduled = false
                guard self.window != nil, let target = self.enclosingScrollView else { return }
                if self.scrollView !== target {
                    self.observations.removeAll()
                    self.scrollView = target
                    self.observations = [
                        target.observe(\.hasHorizontalScroller, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } },
                        target.observe(\.hasVerticalScroller, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } },
                        target.observe(\.scrollerStyle, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } }
                    ]
                }
                self.apply()
            }
        }
        private func apply() {
            guard !applying, let scrollView else { return }
            applying = true
            defer { applying = false }
            if scrollView.borderType != .noBorder { scrollView.borderType = .noBorder }
            AOMScrollBars.apply(to: scrollView, hide: mode == .hidden)
        }
    }
}

/// 7.54: a floating panel's scroll view keeps a thin overlay scroller, shown
/// while scrolling, with a mouse attached too (the legacy bar drew a thick
/// gutter beside the launcher's rows). 7.56: "Show scroll bars: Always" keeps
/// the bar (`AOMScrollBars`). Wraps the scroll view's content, so the chrome
/// finds its scroll view from inside.
struct AOMOverlayScrollers<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content.background(NativeScrollChrome(.overlay))
    }
}

extension View {
    /// 7.54: a list in a rounded well. The `.bordered` list style drew a
    /// square 1 px frame — dark right angles inside rounded sheets and cards.
    func aomListWell(alternatesRows: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        return listStyle(.inset(alternatesRowBackgrounds: alternatesRows))
            .scrollContentBackground(.hidden)
            .background(AOMColor.sunken, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5).allowsHitTesting(false))
    }
}
