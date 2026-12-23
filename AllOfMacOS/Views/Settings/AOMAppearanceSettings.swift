import AOMCore
import SwiftUI

// 9.0-g: the three settings pages 9.0 adds — Appearance's theme, Contexts and
// Modules — each a set of grouped rows like the rest of Settings.

// MARK: - Appearance › Theme

/// The theme engine's numbers (Linear's three-variable generator): the
/// surfaces' hue and the contrast, with the accent as the swatch row beside
/// them, and two live window thumbnails, Light and Dark.
struct AOMThemeSettingsRow: View {
    @ObservedObject private var store = AOMThemeStore.shared
    @EnvironmentObject private var appState: AppState

    static let keywords = ["theme", "hue", "contrast", "color", "colour", "palette", "테마", "색상", "바탕", "대비",
                           "light", "dark", "라이트", "다크", "preview", "미리보기"]

    @State private var dragging = false

    var body: some View {
        let theme = store.shown
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Surface hue", detail: Self.hueWord(theme.baseHue)) {
                Slider(value: Binding(get: { theme.baseHue }, set: { hue in store.choose { $0.baseHue = hue.rounded() } }),
                       in: AOMTheme.hueRange, onEditingChanged: edited)
                    .frame(width: AOMSize.themeSlider)
                    .accessibilityLabel("Surface hue")
                    .accessibilityValue("\(Int(theme.baseHue)) degrees, \(Self.hueWord(theme.baseHue))")
            }
            AOMSettingRow("Contrast", detail: "\(Int(theme.contrast)) of 100") {
                Slider(value: Binding(get: { theme.contrast }, set: { contrast in store.choose { $0.contrast = contrast.rounded() } }),
                       in: AOMTheme.contrastRange, onEditingChanged: edited)
                    .frame(width: AOMSize.themeSlider)
                    .accessibilityLabel("Contrast")
                    .accessibilityValue("\(Int(theme.contrast)) of 100")
            }
            AOMSettingRow("Preview", detail: "Light and Dark with these numbers") {
                Button("Reset") { store.reset() }
                    .buttonStyle(AOMSoftButtonStyle())
                    .disabled(theme == .standard)
                    .help("Back to macOS's own greys and the standard contrast")
            }
            HStack(spacing: AOMSpace.x4) {
                AOMThemeThumbnail(theme: theme, dark: false, accent: appState.accentColorChoice.color)
                AOMThemeThumbnail(theme: theme, dark: true, accent: appState.accentColorChoice.color)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x3)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("settings.theme", ["hue": Int(theme.baseHue), "contrast": Int(theme.contrast),
                                                  "thumbnails": 2])
#endif
        }
        // The arrow keys and VoiceOver move a slider without a hand on it.
        .task(id: store.draft) {
            guard store.draft != nil, !dragging else { return }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            if !dragging { store.applyDraft() }
        }
        .onDisappear { store.applyDraft() }
    }

    private func edited(_ editing: Bool) {
        dragging = editing
        if !editing { store.applyDraft() }
    }

    /// Pure: a word for the hue, so the value is not only a colour.
    static func hueWord(_ hue: Double) -> String {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        switch h {
        case ..<20, 340...: return "Rose"
        case ..<55: return "Sand"
        case ..<100: return "Paper"
        case ..<170: return "Sage"
        case ..<220: return "Mist"
        case ..<276: return "Slate"
        case ..<296: return "Neutral"
        default: return "Lilac"
        }
    }
}

/// A small window drawn from the theme's own numbers: the sidebar wash, a
/// selected row in the accent, a group box and a card on the canvas.
struct AOMThemeThumbnail: View {
    let theme: AOMTheme
    let dark: Bool
    let accent: Color

    private func fill(_ role: AOMTheme.Role) -> Color {
        let rgb = theme.rgb(role, dark: dark)
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    ForEach(0..<4, id: \.self) { index in
                        Capsule().fill(index == 1 ? accent.opacity(0.85) : fill(.textGuide).opacity(0.5))
                            .frame(height: AOMSpace.x1)
                    }
                }
                .padding(AOMSpace.x2)
                .frame(width: AOMSize.themeThumbnailSidebar)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(fill(.sidebarWash))
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Capsule().fill(fill(.text)).frame(width: AOMSize.themeThumbnailSidebar, height: AOMSpace.x2)
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .fill(fill(.group))
                        .overlay(alignment: .leading) {
                            Capsule().fill(fill(.textGuide)).frame(width: AOMSize.themeThumbnailSidebar / 2, height: AOMSpace.x1)
                                .padding(.leading, AOMSpace.x2)
                        }
                        .frame(height: AOMSpace.x5)
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .fill(fill(.object))
                        .frame(height: AOMSpace.x5)
                }
                .padding(AOMSpace.x2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(fill(.canvas))
            }
            .frame(height: AOMSize.themeThumbnail)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .strokeBorder(AOMColor.hairline, lineWidth: 1)
            }
            .accessibilityHidden(true)
            Text(dark ? "Dark" : "Light")
                .aomText(AOMFont.callout, AOMColor.textGuide)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(dark ? "Dark" : "Light") preview")
    }
}

// MARK: - Contexts

extension AOMContextKind {
    var color: Color {
        let rgb = self.rgb
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    /// What turns this context on by itself (the auto guess).
    var trigger: String {
        switch self {
        case .classwork: "A class, or a meeting AOM alerts you to, within 10 minutes"
        case .build: "Xcode, a terminal or a code editor is in front"
        case .everyday: "Any other time"
        }
    }
}

/// Class, Build and Everyday: an icon in the context's colour, the name, what
/// turns each on and a way to choose one by hand. The words "On · auto" and
/// "On · chosen" say the state; the colour never does alone.
struct AOMContextSettingsRows: View {
    @ObservedObject private var store = AOMContextStore.shared

    static let keywords = ["context", "contexts", "class", "build", "everyday", "auto", "calendar", "front app",
                           "컨텍스트", "수업", "개발", "일상", "맥락", "자동"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(AOMContextKind.allCases) { kind in
                let current = store.current == kind
                HStack(spacing: AOMSpace.x3) {
                    AOMIconTile(kind.symbol, tint: kind.tint, size: AOMIcon.launcherTile)
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text(kind.title).aomText(AOMFont.body, AOMColor.text)
                        Text(kind.trigger).aomText(AOMFont.caption, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: AOMSpace.x2)
                    if current {
                        Text(store.state.isAuto ? "On · auto" : "On · chosen")
                            .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                    }
                    Button(store.state.manual == kind ? "Back to Auto" : "Use") { store.choose(kind) }
                        .buttonStyle(AOMSoftButtonStyle())
                        .help("⌃\(kind.shortcutDigit) in the main window")
                }
                .padding(.horizontal, AOMSpace.x3)
                .frame(minHeight: AOMSize.boardRow)
                .overlay(alignment: .top) {
                    if kind != AOMContextKind.allCases.first {
                        AOMRowDivider(inset: AOMSpace.x3 + AOMIcon.launcherTile + AOMSpace.x3)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(kind.title) context, \(current ? "on" : "off")")
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.contexts", ["current": store.current.rawValue, "auto": store.state.isAuto,
                                                 "count": AOMContextKind.allCases.count])
#endif
    }
}

extension AOMContextKind {
    var tint: AOMTint {
        switch self {
        case .classwork: .blue
        case .build: .green
        case .everyday: .sunrise
        }
    }
}

// MARK: - Modules

/// Each tool's own settings pane, one row each, after the on/off switches.
struct AOMModuleSettingsLinks: View {
    static let panes: [SettingsCategory] = [.menuBar, .windows, .input, .capture, .clipboard, .automation]
    static let keywords = ["module settings", "tool settings", "모듈 설정", "도구 설정"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.panes) { pane in
                Button {
                    NotificationCenter.default.post(name: .aomShowSettingsCategory, object: pane.rawValue)
                } label: {
                    HStack(spacing: AOMSpace.x3) {
                        AOMIconTile(identity: pane.identity, size: AOMIcon.launcherTile)
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(pane.title).aomText(AOMFont.body, AOMColor.text)
                            Text(pane.purpose).aomText(AOMFont.caption, AOMColor.textGuide)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: AOMSpace.x2)
                        Image(systemName: "chevron.right").font(AOMFont.callout.weight(.semibold))
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .padding(.horizontal, AOMSpace.x3)
                    .frame(minHeight: AOMSize.boardRow)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .overlay(alignment: .top) {
                    if pane != Self.panes.first {
                        AOMRowDivider(inset: AOMSpace.x3 + AOMIcon.launcherTile + AOMSpace.x3)
                    }
                }
                .accessibilityLabel("Open \(pane.title) settings")
            }
        }
    }
}
