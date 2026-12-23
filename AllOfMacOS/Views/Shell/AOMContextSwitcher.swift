import AOMCore
import SwiftUI

/// 9.0 (second pass): the context in the sidebar's footer — one dot in its
/// colour that opens a menu with Auto, Class, Build and Everyday by name.
/// The first pass drew three unlabelled circles nobody could read. ⌃⌥1–⌃⌥3
/// still choose from anywhere in the main window (⌃1–⌃3 until 9.2, which are
/// macOS's keys to switch desktops), and choosing the context already chosen
/// goes back to auto.
struct AOMContextSwitcher: View {
    /// The icon rail: a click goes to the next context.
    var rail = false
    @ObservedObject private var store = AOMContextStore.shared
    @Environment(\.aomContrast) private var contrast

    private var current: AOMContextKind { store.state.current }
    private var stateWord: String { store.state.isAuto ? "auto" : "chosen" }

    var body: some View {
        Group {
            if rail {
                Button { store.choose(next(after: current)) } label: { dot(current) }
                    .buttonStyle(LauncherChipPressStyle())
                    .help("\(current.title) · \(stateWord). Click for the next context")
            } else {
                Menu {
                    Section("Context") {
                        Toggle(store.state.isAuto ? "Auto (\(store.state.auto.title))" : "Auto", isOn: Binding(get: { store.state.isAuto }, set: { on in
                            if on, let manual = store.state.manual { store.choose(manual) }
                        }))
                        ForEach(AOMContextKind.allCases) { kind in
                            Toggle(kind.title, isOn: Binding(get: { store.state.manual == kind }, set: { _ in store.choose(kind) }))
                        }
                    }
                } label: {
                    dot(current)
                }
                // The borderless menu draws its label in the accent and drops the disc.
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("\(current.title) · \(stateWord) (⌃⌥1 to ⌃⌥3)")
            }
        }
        .background { shortcuts }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Context")
        .accessibilityValue("\(current.title), \(stateWord)")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.context", ["current": current.rawValue, "auto": store.state.isAuto, "rail": rail])
#endif
    }

    /// The context's symbol on a disc in its colour; plain ink with Increase
    /// Contrast, where the symbol and the tooltip carry it.
    private func dot(_ kind: AOMContextKind) -> some View {
        Image(systemName: kind.symbol)
            .font(AOMFont.badge)
            .foregroundStyle(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .frame(width: AOMSize.contextDisc, height: AOMSize.contextDisc)
            .background {
                if contrast != .increased { Circle().fill(kind.day.color) }
            }
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .contentShape(Circle())
    }

    private func next(after kind: AOMContextKind) -> AOMContextKind {
        let all = AOMContextKind.allCases
        return all[((all.firstIndex(of: kind) ?? 0) + 1) % all.count]
    }

    /// ⌃⌥1–⌃⌥3, active while the main window is key.
    private var shortcuts: some View {
        ZStack {
            ForEach(AOMContextKind.allCases) { kind in
                Button("") { store.choose(kind) }
                    .keyboardShortcut(KeyEquivalent(Character(String(kind.shortcutDigit))), modifiers: [.control, .option])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

extension AOMContextKind {
    /// The disc's colour, which a white symbol reads on.
    var day: AOMTint.Day {
        switch self {
        case .classwork: .classwork
        case .build: .focus
        case .everyday: .event
        }
    }

    /// What the context looks like without its colour.
    var symbol: String {
        switch self {
        case .classwork: "graduationcap.fill"
        case .build: "hammer.fill"
        case .everyday: "sun.max.fill"
        }
    }
}
