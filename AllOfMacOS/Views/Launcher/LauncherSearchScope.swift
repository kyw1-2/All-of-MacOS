import AOMCore
import SwiftUI

extension QuickCommandPalette {
    /// 9.0-f (Tahoe Spotlight's filters): six chips under the search line,
    /// All ⌘0 and the five sources ⌘1–⌘5. Apps keeps its 8.18 scope (the
    /// running apps) and is reached with ⌃⇥ or its chip, without a digit.
    enum SearchScope: String, CaseIterable, Hashable {
        case all = "All"
        case tools = "Tools"
        case clips = "Clips"
        case captures = "Captures"
        case files = "Files"
        case actions = "Actions"
        case apps = "Apps"

        /// ⌘ and this digit pick the chip.
        var digit: Int? {
            switch self {
            case .all: 0
            case .tools: 1
            case .clips: 2
            case .captures: 3
            case .files: 4
            case .actions: 5
            case .apps: nil
            }
        }

        static func forDigit(_ digit: Int) -> Self? { allCases.first { $0.digit == digit } }

        func next(backward: Bool) -> Self {
            let scopes = Self.allCases
            let index = scopes.firstIndex(of: self) ?? 0
            return scopes[(index + (backward ? scopes.count - 1 : 1)) % scopes.count]
        }

        var prompt: String {
            switch self {
            case .all: "Search apps, files and commands"
            case .tools: "Find a tool, command or setting"
            case .clips: "Search what you copied"
            case .captures: "Search your captures"
            case .files: "Search files and folders"
            case .actions: "Find an automation, scene or script"
            case .apps: "Search installed apps"
            }
        }

        var emptyTitle: String {
            switch self {
            case .all: "Nothing here yet"
            case .tools: "No commands to show"
            case .clips: "Nothing copied yet"
            case .captures: "No captures yet"
            case .files: "No recent files or favorite folders"
            case .actions: "No automations, scenes or scripts yet"
            case .apps: "No running apps to show"
            }
        }

        var symbol: String {
            switch self {
            case .all: "magnifyingglass"
            case .tools: "wrench.and.screwdriver"
            case .clips: "doc.on.clipboard"
            case .captures: "camera.viewfinder"
            case .files: "folder"
            case .actions: "bolt"
            case .apps: "square.grid.2x2"
            }
        }

        /// "⌘3" on the chip, nothing for Apps.
        var keyLabel: String? { digit.map { "⌘\($0)" } }
    }

    func selectScope(_ scope: SearchScope) {
        guard scope != searchScope else { isFieldFocused = true; return }
        searchScope = scope
        selectedID = nil
        pendingSelection = nil
        actionTarget = nil
        isFieldFocused = true
        if scope == .all { queryChanged72() }
    }

    /// 9.0-f: the chip row right under the search line. The chosen chip is
    /// filled and says so to VoiceOver; the digits stay visible so the keys
    /// are learnt by looking. Narrow panels drop the keycaps, never a chip.
    func scopeChips(width: CGFloat) -> some View {
        let showsKeys = width >= 640
        return ScrollView(.horizontal) {
            HStack(spacing: AOMSpace.x1) {
                ForEach(SearchScope.allCases, id: \.self) { scope in
                    LauncherScopeChip(scope: scope, chosen: scope == searchScope,
                                      showsKey: showsKeys, selection: launcherSelection) {
                        selectScope(scope)
                    }
                }
            }
            .padding(.horizontal, AOMSpace.x4)
        }
        .scrollIndicators(.never)
        .frame(height: AOMSize.launcherChipRow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search scope")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("launcher.chips", ["scope": searchScope.rawValue, "count": SearchScope.allCases.count])
#endif
    }
}

/// One scope chip: its name and ⌘ digit, dipping when pressed. 9.0 (second
/// pass): words only — seven glyphs beside seven words was a row of noise —
/// and never a keyboard stop, so the search field keeps the focus and no
/// ring is cut off by the row's edge.
struct LauncherScopeChip: View {
    let scope: QuickCommandPalette.SearchScope
    let chosen: Bool
    let showsKey: Bool
    let selection: Color
    let choose: () -> Void
    @State private var hovering = false
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        Button(action: choose) {
            HStack(spacing: AOMSpace.x1) {
                Text(scope.rawValue)
                    .aomText(AOMFont.body.weight(chosen ? .semibold : .medium), chosen ? AOMCraftColor.ink : AOMCraftColor.inkSecondary)
                if showsKey, let key = scope.keyLabel {
                    Text(key)
                        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSize.launcherChip)
            .background {
                let shape = Capsule(style: .continuous)
                if chosen { shape.fill(selection) } else if hovering { shape.fill(AOMColor.rowHover) }
                // Whole points: half of one goes missing on a display without Retina.
                if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: chosen ? 2 : 1) }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(LauncherChipPressStyle())
        .focusable(false)
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
        .help(scope.keyLabel.map { "\(scope.rawValue) (\($0))" } ?? "\(scope.rawValue) (⌃⇥)")
        .accessibilityLabel(scope.rawValue)
        .accessibilityValue(chosen ? "Chosen" : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The DESIGN.md press dip (0.97 on the hover curve).
struct LauncherChipPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
    }
}
