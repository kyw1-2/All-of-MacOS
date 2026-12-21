import AOMCore
import SwiftUI

/// 9.0-d (redesign spec, "사이드바" › context switcher; Arc's Space dots):
/// three dots at the bottom of the sidebar — Class, Build, Everyday — and
/// the current one in words ("Build · auto"). A guessed context draws a
/// dashed rim; one chosen by hand is filled. Choosing it again goes back to
/// auto. ⌃1–⌃3 choose them from anywhere in the main window. With Increase
/// Contrast the dots become the names, since the colours step back there.
struct AOMContextSwitcher: View {
    /// The icon rail: the current dot alone; a click goes to the next one.
    var rail = false
    @ObservedObject private var store = AOMContextStore.shared
    @Environment(\.colorSchemeContrast) private var contrast

    private var increased: Bool { contrast == .increased }
    private var current: AOMContextKind { store.state.current }
    private var stateWord: String { store.state.isAuto ? "auto" : "chosen" }

    var body: some View {
        Group {
            if rail {
                Button { store.choose(next(after: current)) } label: { dot(current) }
                    .buttonStyle(AOMContextPressStyle())
                    .help("\(current.title) · \(stateWord). Click for the next context")
            } else if increased {
                HStack(spacing: AOMSpace.x1) {
                    ForEach(AOMContextKind.allCases) { kind in
                        Button(kind.title) { store.choose(kind) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fontWeight(kind == current ? .bold : .regular)
                            .accessibilityAddTraits(kind == current ? .isSelected : [])
                    }
                    Text(store.state.isAuto ? "Auto" : "Chosen").aomText(AOMFont.caption, AOMColor.text)
                }
            } else {
                HStack(spacing: AOMSpace.x2) {
                    HStack(spacing: AOMSpace.x1) {
                        ForEach(AOMContextKind.allCases) { kind in
                            Button { store.choose(kind) } label: { dot(kind) }
                                .buttonStyle(AOMContextPressStyle())
                                .help("\(kind.title) (⌃\(kind.shortcutDigit))")
                                .accessibilityLabel(kind.title)
                                .accessibilityAddTraits(kind == current ? .isSelected : [])
                        }
                    }
                    Text("\(current.title) · \(stateWord)")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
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

    /// The current context is a filled dot (chosen) or a dashed ring around
    /// a filled one (auto); the others are hollow rings.
    private func dot(_ kind: AOMContextKind) -> some View {
        let colour = AOMDayRibbonView.color(kind == .classwork ? .classwork : kind == .build ? .focus : .event)
        let selected = kind == current
        return ZStack {
            if selected {
                Circle().fill(colour).padding(store.state.isAuto ? AOMSize.contextRing * 2 : 0)
                if store.state.isAuto {
                    Circle().strokeBorder(colour, style: StrokeStyle(lineWidth: AOMSize.contextRing, dash: AOMSize.contextDash))
                }
            } else {
                Circle().strokeBorder(colour, lineWidth: AOMSize.contextRing)
            }
        }
        .frame(width: AOMSize.contextDot, height: AOMSize.contextDot)
        .frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
        .contentShape(Circle())
    }

    private func next(after kind: AOMContextKind) -> AOMContextKind {
        let all = AOMContextKind.allCases
        return all[((all.firstIndex(of: kind) ?? 0) + 1) % all.count]
    }

    /// ⌃1–⌃3, active while the main window is key.
    private var shortcuts: some View {
        ZStack {
            ForEach(AOMContextKind.allCases) { kind in
                Button("") { store.choose(kind) }
                    .keyboardShortcut(KeyEquivalent(Character(String(kind.shortcutDigit))), modifiers: .control)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

private struct AOMContextPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
    }
}
