import AOMCore
import SwiftUI

/// 9.0: one progress ring for the app — the Focus clock, Today's readings,
/// Mac Health and the island — as the Batteries widget draws its own: a faint
/// track in the ring's own colour and a round-capped arc that fills clockwise.
/// The number or word beside it says the value; the ring only shows how far
/// along it is.
struct AOMRing: View {
    let fraction: Double
    var tint: AOMTint = .blue
    var lineWidth: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let share = min(1, max(0, fraction.isFinite ? fraction : 0))
        ZStack {
            Circle().strokeBorder(tint.bottomColor.opacity(0.18), lineWidth: lineWidth)
            Circle().inset(by: lineWidth / 2)
                .trim(from: 0, to: share)
                .stroke(tint.bottomColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        // 9.2: for a step of a fiftieth. A clock moves its ring by a 1500th
        // each second, and that was drawn over a third of the second.
        .animation(reduceMotion ? nil : AOMMotion.standardCurve, value: Int(share * 50))
        .accessibilityHidden(true)
    }
}

/// A focus round's ring: indigo while focusing, green in a break.
struct FocusRing: View {
    let progress: Double
    var lineWidth: CGFloat = 4
    var isBreak = false

    var body: some View { AOMRing(fraction: progress, tint: isBreak ? .green : .indigo, lineWidth: lineWidth) }
}

/// A white card with a title and one trailing control: a cell of Today,
/// Recap and System Tools. The title is the group's heading for VoiceOver.
struct AOMBentoCard<Trailing: View, Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, detail: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                Text(title).aomText(AOMFont.cardTitle, AOMColor.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1) }
                Spacer(minLength: 0)
                trailing
            }
            .frame(minHeight: AOMIcon.hitArea)
            content
        }
        .padding(AOMSpace.x5)
        // Cards that share a row share its height.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
    }
}

/// The way from a card to its page: a chevron on a soft disc, as the App
/// Store's and Health's cards have.
struct AOMCardOpenButton: View {
    let label: String
    let action: () -> Void

    init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .aomText(AOMFont.callout.weight(.bold), AOMColor.textGuide)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .background(AOMColor.sunken, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(AOMPressStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The words that open and close a part in place, pressed anywhere on them.
struct AOMFoldButton: View {
    let title: String
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, isExpanded: Binding<Bool>) {
        self.title = title
        self._isExpanded = isExpanded
    }

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : AOMMotion.standard) { isExpanded.toggle() }
        } label: {
            Label(title, systemImage: isExpanded ? "chevron.down" : "chevron.right")
        }
        .buttonStyle(AOMSoftButtonStyle())
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

/// A page's folded part: its name with a chevron, and a line on what is in it.
/// 9.10: the line is a capsule pressed anywhere, a step lower than the settings
/// it opens; it was a card with a chevron on a disc at its far end. 9.12: words
/// only, no badge before them.
struct AOMDisclosureCardStyle: DisclosureGroupStyle {
    var detail: String?
    /// What follows the page's subject: a row on the page under a thin line,
    /// not one more card.
    var isQuiet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: isQuiet ? AOMSpace.x3 : AOMSpace.x5) {
            if isQuiet { AOMDivider() }
            Button {
                withAnimation(reduceMotion ? nil : AOMMotion.standard) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: AOMSpace.x3) {
                    HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
                        configuration.label.aomText(AOMFont.headline.weight(.semibold), AOMColor.text).fixedSize()
                        if let detail { Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                }
                .padding(.horizontal, isQuiet ? AOMSpace.x1 : AOMSpace.x5)
                .frame(minHeight: isQuiet ? AOMSize.rowStandard : AOMSize.foldRow)
                .contentShape(Rectangle())
            }
            .modifier(AOMDisclosureFace(isQuiet: isQuiet))
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content.transition(.opacity) }
        }
    }
}

private struct AOMDisclosureFace: ViewModifier {
    let isQuiet: Bool
    func body(content: Content) -> some View {
        if isQuiet { content.buttonStyle(AOMRowButtonStyle()) } else { content.buttonStyle(AOMModuleButtonStyle()) }
    }
}

/// A card that is one button: it lifts a little under the pointer and dips
/// when pressed.
struct AOMCardButtonStyle: ButtonStyle {
    var radius: CGFloat = AOMRadius.card
    var fill: Color?

    func makeBody(configuration: Configuration) -> some View {
        AOMCardButtonBody(configuration: configuration, radius: radius, fill: fill)
    }
}

private struct AOMCardButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let fill: Color?
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .aomCardBackground(radius: radius, hovering: hovering && isEnabled, fill: fill)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(isEnabled ? 1 : AOMDim.off)
            .aomPressDip(configuration.isPressed)
            .onHover { hovering = $0 }
            .aomAnimation(.hover, value: hovering)
    }
}

/// A few values as large chips side by side, one chosen (Clock's presets): one
/// click instead of a pop-up's two. The chosen chip is filled and bold.
struct AOMChoiceChips<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    init(_ title: String, values: [Value], selection: Binding<Value>, label: @escaping (Value) -> String) {
        self.title = title
        self.values = values
        self._selection = selection
        self.label = label
    }

    var body: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            ForEach(values, id: \.self) { value in
                let chosen = value == selection
                Button { selection = value } label: {
                    Text(label(value))
                        .font(AOMFont.metric)
                        .foregroundStyle(chosen ? AOMColor.onAccent(AOMColor.accent) : AOMColor.text)
                        .padding(.horizontal, AOMSpace.x3)
                        .frame(minWidth: AOMSpace.x10, minHeight: AOMSize.rowStandard)
                        .background(chosen ? AOMColor.accent : AOMColor.sunken, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(AOMPressStyle())
                .accessibilityLabel("\(title) \(label(value))")
                .accessibilityAddTraits(.aomSelected(chosen, base: .isButton))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
