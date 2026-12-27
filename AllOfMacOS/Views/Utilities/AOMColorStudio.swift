import AOMCore
import AppKit
import SwiftUI

/// 9.0: colours picked from the screen, kept and written the way they're
/// needed (Sip, Pika, ColorSlurp). Picking copies the format used last.
@MainActor
final class AOMColorShelf: ObservableObject {
    static let shared = AOMColorShelf()
    static let storageKey = "AOMColorShelf"
    static let formatKey = "AOMColorFormat"
    static let limit = 30

    @Published private(set) var colors: [AOMRGB] = []
    @Published var format: AOMColorFormat { didSet { defaults.set(format.rawValue, forKey: Self.formatKey) } }
    private var sampler: NSColorSampler?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        colors = (defaults.stringArray(forKey: Self.storageKey) ?? []).compactMap(AOMColorFormat.parse)
        format = AOMColorFormat(rawValue: defaults.string(forKey: Self.formatKey) ?? "") ?? .hex
    }

    /// The newest first; a colour picked again moves to the front.
    func add(_ color: AOMRGB) {
        colors.removeAll { $0.hex == color.hex }
        colors.insert(color, at: 0)
        if colors.count > Self.limit { colors.removeLast(colors.count - Self.limit) }
        save()
    }

    func remove(_ color: AOMRGB) {
        colors.removeAll { $0.hex == color.hex }
        save()
    }

    private func save() { if !PresetManager.isUIPreview { defaults.set(colors.map(\.hex), forKey: Self.storageKey) } }

    /// macOS's own loupe; Esc leaves everything as it was.
    func pick(copies: Bool = true) {
        let loupe = NSColorSampler()
        sampler = loupe
        loupe.show { [weak self] color in
            MainActor.assumeIsolated {
                self?.sampler = nil
                guard let self, let color = color?.usingColorSpace(.sRGB) else { return }
                let rgb = AOMRGB(Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
                self.add(rgb)
                guard copies else { return }
                self.copy(rgb, as: self.format)
            }
        }
    }

    func copy(_ color: AOMRGB, as format: AOMColorFormat) {
        self.format = format
        let text = format.text(color)
        AOMPlainText.write(text)
        GestureHUD.shared.show(title: "Color Copied", detail: text, icon: "eyedropper")
    }

    static func open() {
        AOMToolWindows.shared.show("color-studio", title: "Color Studio", size: NSSize(width: 560, height: 564),
                                   minSize: NSSize(width: 500, height: 564), autosave: "AOMColorStudio") { AOMColorStudioView() }
    }

    static let samples = ["#1D70F0", "#EE612C", "#18A263", "#F0930F", "#8E47E6", "#EA3A6E", "#0F9F92"].compactMap(AOMColorFormat.parse)
}

extension AOMRGB {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

/// A button on a picked colour: the accent's blue is lost on a blue one, so it
/// is made of what reads there.
private struct AOMOnColorButtonStyle: ButtonStyle {
    let ink: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AOMFont.body.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, AOMSpace.x4)
            .frame(minHeight: AOMButtonMetrics.height(.large))
            .background(ink.opacity(configuration.isPressed ? 0.32 : 0.18), in: Capsule())
            .contentShape(Capsule())
    }
}

struct AOMColorStudioView: View {
    @ObservedObject private var shelf = AOMColorShelf.shared
    @State private var chosen: AOMRGB?
    @State private var typed = ""

    private var colors: [AOMRGB] { PresetManager.isUIPreview ? AOMColorShelf.samples : shelf.colors }
    private var current: AOMRGB { chosen ?? colors.first ?? AOMRGB(0.114, 0.439, 0.941) }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            hero
            // A code on two lines keeps its height in a low window.
            formats.fixedSize(horizontal: false, vertical: true)
            contrast
            shelfRow
        }
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AOMColor.canvas)
        .aomButtonDefaults()
        .font(AOMFont.body)
        // The newest pick is the one on show.
        .onChange(of: shelf.colors.first?.hex) { _, _ in chosen = nil }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("color.studio", ["colors": colors.count, "formats": AOMColorFormat.allCases.count])
#endif
    }

    private var hero: some View {
        // 9.2: white was taken from 3:1 on, too little for the small line of
        // numbers. 9.4: from 4.5:1 on, where black may be a hair ahead.
        let white = AOMColorMath.contrast(AOMRGB(1, 1, 1), current), black = AOMColorMath.contrast(AOMRGB(0, 0, 0), current)
        let ink = white >= 4.5 || white >= black ? Color.white : Color.black
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(current.hex).font(AOMFont.greeting).textSelection(.enabled)
                Text(AOMColorFormat.oklch.text(current)).font(AOMFont.body)
            }
            Spacer(minLength: 0)
            Button { shelf.pick() } label: { Label("Pick Color", systemImage: "eyedropper") }
                .buttonStyle(AOMOnColorButtonStyle(ink: ink))
                .keyboardShortcut(.defaultAction)
        }
        .foregroundStyle(ink)
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, minHeight: AOMSize.colorWell, alignment: .bottomLeading)
        .aomCardBackground(radius: AOMRadius.panel, fill: current.color)
        .accessibilityElement(children: .contain)
    }

    private var formats: some View {
        VStack(spacing: 0) {
            ForEach(AOMColorFormat.allCases) { format in
                Button { shelf.copy(current, as: format) } label: {
                    HStack(spacing: AOMSpace.x3) {
                        Text(format.title).aomText(AOMFont.body.weight(.medium), AOMColor.textGuide).frame(width: AOMSpace.x10 * 2, alignment: .leading)
                        // Whole, on two lines where it has to: this is what gets copied.
                        Text(format.text(current)).aomText(AOMFont.mono, AOMColor.text)
                            .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "doc.on.doc").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                    }
                    .padding(.horizontal, AOMSpace.x3)
                    .padding(.vertical, AOMSpace.x1)
                    .frame(minHeight: AOMSize.rowSingle)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .help("Copy as \(format.title)")
                .accessibilityLabel("Copy \(format.title), \(format.text(current))")
            }
        }
        .padding(.vertical, AOMSpace.x1)
        .aomCardBackground()
    }

    /// The colour as a background for white and for black type, and as type on
    /// white: the ratio and what it is good for, in words.
    private var contrast: some View {
        HStack(spacing: AOMSpace.x3) {
            sample("White on it", ink: .white, ground: current.color, ratio: AOMColorMath.contrast(AOMRGB(1, 1, 1), current))
            sample("Black on it", ink: .black, ground: current.color, ratio: AOMColorMath.contrast(AOMRGB(0, 0, 0), current))
            sample("On white", ink: current.color, ground: .white, ratio: AOMColorMath.contrast(AOMRGB(1, 1, 1), current))
        }
    }

    private func sample(_ title: String, ink: Color, ground: Color, ratio: Double) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text("Aa").font(AOMFont.focus).foregroundStyle(ink)
                .frame(width: AOMSpace.x12, height: AOMSpace.x10)
                .background(ground, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).aomText(AOMFont.callout, AOMColor.textGuide)
                Text(String(format: "%.1f:1", ratio)).aomText(AOMFont.metric, AOMColor.text)
                Text(AOMColorFormat.grade(ratio)).aomText(AOMFont.callout, AOMColor.text)
            }
            .lineLimit(1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x2 + AOMSpace.x0_5)
        .aomCardBackground()
        .accessibilityElement(children: .combine)
    }

    private func addTyped() {
        guard let color = AOMColorFormat.parse(typed) else {
            // 9.3.1: Return did nothing, and nothing said what it waits for.
            if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                GestureHUD.shared.show(title: "Not a Hex Color", detail: "Type it like #1D70F0 or #19F.", icon: "eyedropper")
            }
            return
        }
        shelf.add(color)
        chosen = color
        typed = ""
    }

    private var shelfRow: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Picked").aomText(AOMFont.section, AOMColor.text)
                Spacer(minLength: 0)
                TextField("#1D70F0", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: AOMSpace.x12 * 2)
                    .onSubmit { addTyped() }
                    .accessibilityLabel("Add a hex color")
            }
            if colors.isEmpty {
                Text("Colors you pick stay here").aomText(AOMFont.body, AOMColor.textGuide)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: AOMSize.colorSwatch), spacing: AOMSpace.x2)], alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(colors, id: \.hex) { color in
                        Button { chosen = color } label: {
                            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(color.color)
                                .frame(width: AOMSize.colorSwatch, height: AOMSize.colorSwatch)
                                .overlay {
                                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                                        .strokeBorder(color.hex == current.hex ? AOMColor.text : AOMColor.hairline, lineWidth: color.hex == current.hex ? 2 : 0.5)
                                }
                        }
                        .buttonStyle(LauncherChipPressStyle())
                        .help(color.hex)
                        .accessibilityLabel(color.hex)
                        .accessibilityAddTraits(.aomSelected(color.hex == current.hex, base: .isButton))
                        .contextMenu {
                            ForEach(AOMColorFormat.allCases) { format in Button("Copy \(format.title)") { shelf.copy(color, as: format) } }
                            Divider()
                            Button("Remove", role: .destructive) { shelf.remove(color) }
                        }
                    }
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomCardBackground()
    }
}
