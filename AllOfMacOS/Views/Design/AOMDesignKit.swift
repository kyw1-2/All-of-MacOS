import AOMCore
import AppKit
import SwiftUI

// AOM design kit: chrome (glass), page chrome, cards with titles, mode
// buttons, scope bars and tiling diagrams. Values come from AOMTokens.swift.
//
// - Content layer: one opaque canvas, opaque cards one fill step above it with
//   no outline, colour only for interaction, status and module identity badges.
// - Functional layer: the system sidebar and toolbar, plus floating chrome
//   (palette, HUDs, Quick Access, shelf, toasts) through `aomChrome`: system
//   Liquid Glass on macOS 26+, an AppKit material before. Never glass on glass,
//   never a hand-made blur, never an extra shadow on glass.

// MARK: - Floating surfaces

/// The role a floating surface plays; it picks the fallback material.
enum AOMFloatingRole {
    /// Panels people work in: the clipboard shelf, capture history, palette.
    case panel
    /// Short-lived status: HUDs, toasts, the recording bar.
    case hud
    /// Control strips floating over the screen: All-In-One, scrolling capture.
    case bar

    var fallbackMaterial: NSVisualEffectView.Material {
        switch self {
        case .panel: return .popover
        case .hud: return .hudWindow
        case .bar: return .popover
        }
    }
}

/// Standard material is the default for floating information. Only the
/// few explicitly selected primary controls opt into custom Liquid Glass.
struct AOMChromeSurface: ViewModifier {
    var radius: CGFloat = AOMRadius.panel
    var interactive = false
    var role: AOMFloatingRole = .panel
    /// Floats over the app's own window (palette, toast) rather than in a panel
    /// of its own, so the fallback blur samples the window, not the desktop.
    var inWindow = true
    var systemGlass = false
    @Environment(\.aomReduceTransparency) private var reduceTransparency
    @Environment(\.aomContrast) private var contrast
    @Environment(\.accessibilityShowBorders) private var showBorders

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content
                .background(AOMColor.raised, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline, lineWidth: 1)
                    .allowsHitTesting(false))
        } else if #available(macOS 26.0, *) {
            let frame = ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: true)
            Group {
                if systemGlass {
                    content.glassEffect(interactive ? .regular.interactive() : .regular, in: frame)
                } else {
                    content.background(.regularMaterial, in: frame)
                }
            }
            .overlay {
                frame.stroke(AOMColor.chromeRim, lineWidth: showBorders ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
        } else {
            content
                // 7.54: masked to the shape — a behind-window blur ignores
                // SwiftUI's clip and showed square corners.
                .background(VisualEffectBackground(material: role.fallbackMaterial,
                                                   blendingMode: inWindow ? .withinWindow : .behindWindow,
                                                   state: .active, cornerRadius: radius))
                .clipShape(shape)
                .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5).allowsHitTesting(false))
                // Panels of their own already get the window shadow; chrome
                // floating inside the main window gets the overlay level.
                .aomElevation(inWindow ? .overlay : .raised, enabled: inWindow)
        }
    }
}

/// Every floating panel (shelf, history, Quick Access, palette, HUDs,
/// recording bar, capture toolbar) uses this; it renders `AOMChromeSurface`.
struct AOMFloatingSurface: ViewModifier {
    var role: AOMFloatingRole = .panel
    var radius: CGFloat = AOMRadius.panel
    /// Floats over the app's own window (palette, welcome) rather than in a
    /// panel of its own.
    var inWindow = false
    var systemGlass = false

    func body(content: Content) -> some View {
        content.modifier(AOMChromeSurface(radius: radius, interactive: false, role: role,
                                          inWindow: inWindow, systemGlass: systemGlass))
    }
}

extension View {
    /// Use for floating functional information, never a page or a card.
    func aomChrome(radius: CGFloat = AOMRadius.panel, interactive: Bool = false,
                   role: AOMFloatingRole = .panel, inWindow: Bool = true) -> some View {
        modifier(AOMChromeSurface(radius: radius, interactive: interactive, role: role, inWindow: inWindow))
    }

    /// Primary action (6.0): the accent-filled AOM button. Use for the one
    /// action a page or sheet exists for.
    @ViewBuilder func aomPrimaryButton() -> some View {
        buttonStyle(AOMPrimaryButtonStyle())
    }

    /// Standard buttons remain legible without placing a glass pill on a
    /// second layer of glass. The compatibility name keeps older callers.
    /// 8.9 (R-04): on macOS 27 and later these are the system glass styles,
    /// so a press gets the system's own bounce; earlier systems keep the
    /// bordered styles. HUDs sit on material, not glass, so this is never
    /// glass on glass.
    @ViewBuilder func aomGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 27.0, *), AOMMotion.usesSystemGlassPress(onMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else if prominent {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// A segmented picker in a toolbar: the system's own, which macOS 26 and
    /// later draw as glass. On a page it is an `AOMSegmented`.
    func aomToolbarSegments() -> some View { pickerStyle(.segmented).tint(nil).accentColor(nil) }

    /// The one top-edge treatment for every page, on its scroll view.
    func aomScrollEdge() -> some View { modifier(AOMScrollEdge()) }

    /// A main-window page filling the detail column. `title` names the page
    /// it is; the shell shows it in the toolbar from the selected tab, since
    /// pages kept alive behind the selected one must not set it. Context
    /// belongs in the page header (`AOMPageHeader`), not in a toolbar subtitle.
    func aomPage(_ title: String) -> some View {
        modifier(AOMPageChrome())
    }

    /// Floating chrome (panels, HUDs, bars) in the shared AOM material.
    func aomFloatingSurface(_ role: AOMFloatingRole = .panel, radius: CGFloat = AOMRadius.panel,
                            inWindow: Bool = false, systemGlass: Bool = false) -> some View {
        modifier(AOMFloatingSurface(role: role, radius: radius, inWindow: inWindow, systemGlass: systemGlass))
    }
}

/// A main-window page's frame. The canvas and the title belong to the shell
/// (`AOMMainShell`).
private struct AOMPageChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Glass buttons side by side on floating chrome (a HUD's actions). macOS 26
/// draws them in one `GlassEffectContainer`, so they sample what is behind
/// them once and stay apart at rest (spacing 0); earlier systems lay them out
/// in a plain row.
struct AOMGlassRow<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    init(spacing: CGFloat = AOMSpace.x2, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: spacing) { content }
            }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

// MARK: - Content cards

struct AOMCardLink: View {
    let title: String
    /// `chevron.right` for links that open a page (the default),
    /// `chevron.down`/`chevron.up` for Show All / Show Less, nil for none.
    var symbol: String?
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, symbol: String? = "chevron.right", action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x0_5) {
                Text(title)
                if let symbol {
                    Image(systemName: symbol).imageScale(.small)
                }
            }
            .aomText(AOMFont.callout.weight(.medium), hovering ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMIcon.row + AOMSpace.x0_5)
            .background(hovering ? AOMColor.track : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(AOMPressStyle())
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help(title)
    }
}

// MARK: - Mode buttons

// MARK: - Scope bar

/// One choice in an `AOMScopeBar`.
struct AOMScopeItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var symbol: String?
    var count: Int?
    /// A coloured dot instead of a glyph (pinboards).
    var dot: Color?
}

/// Filters for the content below as a row of quiet capsules; the selected
/// one carries the accent. Counts read as part of the label, so "Trackpad 7"
/// answers what the filter holds before it is chosen. Scrolls sideways when
/// space runs out instead of truncating.
struct AOMScopeBar<ID: Hashable>: View {
    let items: [AOMScopeItem<ID>]
    @Binding var selection: ID
    var accessibilityLabel: String = "Filter"
    /// Pages with room for a second line can keep every choice legible.
    var wrapsLabels = false
    /// A row that shares its line can offer the glyph chips as the next choice,
    /// before anything beside them has to shrink.
    var startsCompact = false

    var body: some View {
        Group {
            if wrapsLabels {
                AOMFlowLayout { chips(compact: false) }
            } else {
                singleLine
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    /// Full labels when they fit; then glyph-and-count chips (the selected one
    /// keeps its title, the rest name themselves in a tooltip and to
    /// VoiceOver); only then a sideways scroll that fades at its trailing edge,
    /// so a cut-off chip never reads as the last one. 7.38 (review: System
    /// Tools at 980 pt was "All" and ten glyphs): once the chips are glyphs,
    /// a menu at the end lists every choice by name.
    private var singleLine: some View {
        ViewThatFits(in: .horizontal) {
            if !startsCompact { row(compact: false) }
            HStack(spacing: AOMSpace.x1) {
                row(compact: true)
                namesMenu
            }
            HStack(spacing: AOMSpace.x1) {
                ScrollView(.horizontal) {
                    row(compact: true).padding(.trailing, AOMSpace.x4)
                }.scrollIndicators(.never)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                namesMenu
            }
        }
    }

    /// Every choice by name and glyph, the current one checked.
    private var namesMenu: some View {
        Menu {
            Picker(accessibilityLabel, selection: $selection) {
                ForEach(items) { item in
                    Group {
                        if let symbol = item.symbol {
                            Label(item.count.map { "\(item.title)  \($0)" } ?? item.title, systemImage: symbol)
                        } else {
                            Text(item.count.map { "\(item.title)  \($0)" } ?? item.title)
                        }
                    }
                    .tag(item.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(accessibilityLabel)
        }
        .menuStyle(.aomSoft)
        .fixedSize()
        .help("Choose by name")
        .accessibilityLabel("\(accessibilityLabel) names")
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) { chips(compact: compact) }
            .padding(.vertical, 1)
            .fixedSize()
    }

    private func chips(compact: Bool) -> some View {
        ForEach(items) { item in
            AOMScopeChip(item: item, selected: item.id == selection,
                         compact: compact && item.id != selection && (item.symbol != nil || item.dot != nil)) {
                selection = item.id
            }
        }
    }
}

private struct AOMScopeChip<ID: Hashable>: View {
    let item: AOMScopeItem<ID>
    let selected: Bool
    /// Glyph and count only; the title moves to the tooltip.
    var compact = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.aomContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    /// Increase Contrast and Differentiate Without Color outline the selected
    /// chip, so selection is not carried by a tint alone (WCAG 1.4.11).
    private var outlined: Bool { selected && (contrast == .increased || differentiateWithoutColor) }

    // 6.0: Linear's view tabs — the selected item on a raised plate with a
    // hairline, the rest plain words; no accent gradient, no shadow.
    var body: some View {
        let shape = Capsule()
        Button(action: action) {
            // 7.46 (Paste, CleanShot): text-only capsules. A glyph appears only
            // when the chip has become one (compact), and a coloured dot when
            // the choice has one (a clip's app, a status).
            HStack(spacing: AOMSpace.x1 + 1) {
                if let dot = item.dot {
                    Circle().fill(dot).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                }
                if compact, let symbol = item.symbol {
                    Image(systemName: symbol).imageScale(.small)
                }
                if !compact { Text(item.title).lineLimit(1) }
                if let count = item.count {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
                }
            }
            .aomText(AOMFont.caption.weight(selected ? .semibold : .medium), selected || hovering ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMFeatureSize.chip)
            .background {
                if selected {
                    shape.fill(AOMColor.labelFill(scheme))
                } else if hovering {
                    shape.fill(AOMColor.rowHover)
                }
            }
            .overlay {
                // Only Increase Contrast and Differentiate Without Color draw an edge.
                if outlined {
                    shape.strokeBorder(Color.primary, lineWidth: 1.2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(item.count.map { "\(item.title), \($0)" } ?? item.title)
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
        .aomAnimation(.hover, value: selected)
        .accessibilityLabel(item.count.map { "\(item.title), \($0)" } ?? item.title)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }
}

/// 7.21 (Vercel Web Interface Guidelines "minimum loading-state duration",
/// Raycast's "no flickering when views appear"): a progress indicator that
/// appears only when the wait passes `delay`. A search that answers in 50 ms
/// no longer flashes a spinner for one frame; a slow one still says it works.
struct AOMDelayedProgress<Content: View>: View {
    var delay: Duration = .milliseconds(200)
    @ViewBuilder var content: () -> Content
    @State private var visible = false

    var body: some View {
        content()
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { visible = true }
            }
    }
}

/// What scrolls passes under a ground of the page's own colour, so the title
/// and the controls over it stay readable; at rest there is none. The window's
/// own was a white band over pages that start with a fixed bar, and it reached
/// over the sidebar (9.10).
private struct AOMScrollEdge: ViewModifier {
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 1 }) { _, now in isScrolled = now }
                .overlay(alignment: .top) {
                    Color.clear.frame(height: 0)
                        .background(AOMColor.canvas, ignoresSafeAreaEdges: .top)
                        .opacity(isScrolled ? 1 : 0)
                        .aomAnimation(.hover, value: isScrolled)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        } else {
            content
        }
    }
}

/// The window's bar without a ground of its own, where `AOMScrollEdge` has one.
struct AOMBareToolbar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.toolbarBackground(.hidden, for: .windowToolbar) } else { content }
    }
}
