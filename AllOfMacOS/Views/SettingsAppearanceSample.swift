import SwiftUI

// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §14): Settings › General opens on a
// small sample of the window — a sidebar, a selected row in the highlight
// colour, the page over the desktop — for System, Light and Dark. Choosing a
// sample sets the appearance. The glass level, Reduce Transparency and
// Increase Contrast change the samples exactly as they change the real window
// (`AOMTranslucency.pageAlpha`). In a narrow pane the samples give way to one
// line naming the current choices; the choice row under it cycles by keyboard.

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
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                samples
                summary
            }
            Label(Self.glassNote(userOn: translucent, level: level,
                                 reduceTransparency: reduceTransparency, increaseContrast: increaseContrast),
                  systemImage: Self.glassSymbol(userOn: translucent, reduceTransparency: reduceTransparency,
                                                increaseContrast: increaseContrast))
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var samples: some View {
        HStack(alignment: .top, spacing: AOMSpace.x4) {
            ForEach(Choice.allCases) { choice in
                let selected = appearance == choice.rawValue
                Button { choose(choice) } label: {
                    VStack(spacing: AOMSpace.x1) {
                        sample(for: choice)
                            .frame(width: Self.sampleSize.width, height: Self.sampleSize.height)
                            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AOMRadius.control + 3, style: .continuous)
                                    .strokeBorder(selected ? appState.accentColorChoice.color : Color.clear, lineWidth: 2)
                                    .padding(-3)
                            )
                            .accessibilityHidden(true)
                        Text(choice.title)
                            .font(selected ? AOMFont.caption.weight(.medium) : AOMFont.caption)
                            .foregroundStyle(selected ? AOMColor.text : AOMColor.textSecondary)
                    }
                    .padding(AOMSpace.x0_5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Use the \(choice.title) appearance")
                .accessibilityLabel("\(choice.title) appearance")
                .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
            }
        }
    }

    /// Narrow: one line for the current choices.
    private var summary: some View {
        Text(Self.summary(appearance: appearance, userOn: translucent, level: level,
                          forcedSolid: reduceTransparency || increaseContrast,
                          accent: appState.accentColorChoice.rawValue.capitalized))
            .font(AOMFont.callout)
            .foregroundStyle(AOMColor.text)
            .lineLimit(2)
    }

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

    /// Pure: the narrow pane's one line ("Dark, Balanced glass, Blue highlight").
    static func summary(appearance: String, userOn: Bool, level: AOMTranslucency.Level,
                        forcedSolid: Bool, accent: String) -> String {
        let look = Choice(rawValue: appearance)?.title ?? Choice.system.title
        let glass = forcedSolid || !userOn ? "solid window" : "\(level.title.lowercased()) glass"
        return "\(look), \(glass), \(accent.lowercased()) highlight"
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
                    ForEach(0..<4, id: \.self) { index in sidebarRow(index) }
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
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .padding(.top, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(page.opacity(alpha))
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(edge, lineWidth: 0.5))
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
