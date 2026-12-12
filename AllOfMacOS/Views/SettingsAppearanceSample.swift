import AOMCore
import SwiftUI

// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §14): Settings › General opens on a
// small sample of the window — a sidebar, a selected row in the highlight
// colour, the page over the desktop — for System, Light and Dark. Choosing a
// sample sets the appearance. The glass level, Reduce Transparency and
// Increase Contrast change the samples exactly as they change the real window
// (`AOMTranslucency.pageAlpha`).
//
// 7.37 (D3): this is Settings' one appearance item. 7.36 put a second row
// under the samples (a picker for the same key); now a narrow pane shows that
// picker in place of the samples, never both. Either way VoiceOver meets one
// "Appearance" group with System, Light and Dark, and each applies from the
// keyboard (Space on a sample, the arrows in the picker).

/// The three appearances as samples to choose from.
struct AppearanceSampleRow: View {
    @EnvironmentObject var appState: AppState
    @AppStorage("AOMAppearance") private var appearance = "system"
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelRaw = AOMTranslucency.Level.balanced.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    enum Choice: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    private var level: AOMTranslucency.Level { AOMTranslucency.Level(rawValue: levelRaw) ?? .balanced }
    private var increaseContrast: Bool { contrast == .increased }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            wide
            narrow
        }
    }

    private var glassNote: String {
        Self.glassNote(userOn: translucent, level: level,
                       reduceTransparency: reduceTransparency, increaseContrast: increaseContrast)
    }

    /// Wide: the three samples, and the glass the window has under them.
    private var wide: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            samples
            Label(glassNote, systemImage: Self.glassSymbol(userOn: translucent, reduceTransparency: reduceTransparency,
                                                            increaseContrast: increaseContrast))
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textGuide)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Narrow: a Settings row like its neighbours, the glass as its detail.
    private var narrow: some View {
        AOMSettingRow(Self.title, detail: glassNote, symbol: "circle.lefthalf.filled", showsDivider: false) {
            picker
        }
    }

    private var samples: some View {
        HStack(alignment: .top, spacing: AOMSpace.x4) {
            ForEach(Choice.allCases) { choice in
                let selected = appearance == choice.rawValue
                Button { choose(choice) } label: {
                    VStack(spacing: AOMSpace.x1) {
                        sample(for: choice)
                            .frame(minWidth: Self.sampleSize.width, maxWidth: 210)
                            .frame(height: Self.sampleSize.height + AOMSpace.x4)
                            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AOMRadius.control + 3, style: .continuous)
                                    .strokeBorder(selected ? appState.accentColorChoice.color : Color.clear, lineWidth: 2)
                                    .padding(-3)
                            )
                            .accessibilityHidden(true)
                        HStack(spacing: AOMSpace.x1) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? appState.accentColorChoice.color : AOMColor.textGuide)
                            Text(choice.title)
                                .font(AOMFont.callout.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
                        }
                        .padding(.top, AOMSpace.x1)
                    }
                    .padding(AOMSpace.x0_5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Use the \(choice.title) appearance")
                .accessibilityLabel(choice.title)
                .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.title)
    }

    /// The same three choices as one control, in place of the samples.
    private var picker: some View {
        Picker(Self.title, selection: Binding(get: { Choice(rawValue: appearance) ?? .system },
                                              set: { choose($0) })) {
            ForEach(Choice.allCases) { choice in Text(choice.title).tag(choice) }
        }
        .labelsHidden()
        .aomSegmented()
        .fixedSize()
        .accessibilityLabel(Self.title)
    }

    static let title = "Appearance"
    /// Search words for the item: 7.36's samples row and picker row together.
    static let keywords = ["sample", "preview", "견본", "미리보기", "theme", "테마", "다크", "라이트", "dark", "light", "system", "외관"]

    @ViewBuilder private func sample(for choice: Choice) -> some View {
        switch choice {
        case .light: SampleWindow(dark: false, alpha: alpha(dark: false), accent: appState.accentColorChoice.color)
        case .dark: SampleWindow(dark: true, alpha: alpha(dark: true), accent: appState.accentColorChoice.color)
        case .system:
            // Half light, half dark, as macOS draws its Auto choice.
            ZStack {
                SampleWindow(dark: false, alpha: alpha(dark: false), accent: appState.accentColorChoice.color)
                SampleWindow(dark: true, alpha: alpha(dark: true), accent: appState.accentColorChoice.color)
                    .mask(SampleDiagonalHalf())
            }
        }
    }

    private func alpha(dark: Bool) -> CGFloat {
        AOMTranslucency.pageAlpha(enabled: translucent, reduceTransparency: reduceTransparency,
                                  increaseContrast: increaseContrast, dark: dark, level: level)
    }

    private func choose(_ choice: Choice) {
        guard appearance != choice.rawValue else { return }
        appearance = choice.rawValue
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
    }

    static let sampleSize = CGSize(width: 128, height: 82)

    /// Pure: the line under the samples — the glass the window has now.
    static func glassNote(userOn: Bool, level: AOMTranslucency.Level,
                          reduceTransparency: Bool, increaseContrast: Bool) -> String {
        if reduceTransparency { return "Solid while Reduce Transparency is on" }
        if increaseContrast { return "Solid while Increase Contrast is on" }
        return userOn ? "\(level.title) glass over the desktop" : "Solid window"
    }

    static func glassSymbol(userOn: Bool, reduceTransparency: Bool, increaseContrast: Bool) -> String {
        if reduceTransparency || increaseContrast { return "accessibility" }
        return userOn ? "square.on.square.dashed" : "square.fill"
    }
}

/// A window drawn small: a sidebar with a selected row, the page with lines
/// of text, over a desktop the page's glass lets through.
private struct SampleWindow: View {
    let dark: Bool
    /// The page tint's alpha (1 = solid), from `AOMTranslucency.pageAlpha`.
    let alpha: CGFloat
    let accent: Color

    private var page: Color { dark ? Color(white: 0.17) : Color(white: 0.97) }
    private var sidebar: Color { dark ? Color(white: 0.24) : Color(white: 0.90) }
    private var ink: Color { dark ? Color.white.opacity(0.32) : Color.black.opacity(0.2) }
    private var edge: Color { dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14) }

    var body: some View {
        ZStack {
            // The desktop behind the window.
            LinearGradient(colors: [Color(red: 0.33, green: 0.52, blue: 0.86), Color(red: 0.84, green: 0.47, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    trafficLights
                    ForEach(0..<5, id: \.self) { index in sidebarRow(index) }
                    Spacer(minLength: 0)
                }
                .padding(5)
                .frame(width: 44)
                .frame(maxHeight: .infinity)
                .background(sidebar.opacity(min(1, alpha + 0.12)))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(dark ? Color.white.opacity(0.7) : Color.black.opacity(0.6)).frame(width: 36, height: 4)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(dark ? Color.white.opacity(0.08) : Color.white.opacity(0.85))
                        .frame(height: 30)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 4) {
                                Capsule().fill(ink).frame(width: 44, height: 3)
                                Capsule().fill(ink).frame(width: 30, height: 3)
                                Capsule().fill(accent).frame(width: 16, height: 3)
                            }
                            .padding(5)
                        }
                    HStack(spacing: AOMSpace.x1) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(ink)
                                .frame(height: 16)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .padding(.top, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(page.opacity(alpha))
            }
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(edge, lineWidth: 0.5))
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 0, trailing: 0))
        }
    }

    /// The second row is the selected one, in the highlight colour.
    private func sidebarRow(_ index: Int) -> some View {
        let selected = index == 1
        let width: CGFloat = selected ? 22 : 18 + CGFloat(index * 3)
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(selected ? accent : Color.clear)
            .frame(height: 9)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(selected ? Color.white.opacity(0.9) : ink)
                    .frame(width: width, height: 3)
                    .padding(.leading, 4)
            }
    }

    private var trafficLights: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(ink).frame(width: 4, height: 4) }
        }
        .padding(.bottom, 2)
    }
}

/// The lower-right half of a rectangle, cut corner to corner.
private struct SampleDiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
