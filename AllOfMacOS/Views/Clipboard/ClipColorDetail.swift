import AOMCore
import AppKit
import SwiftUI

/// A copied colour beside the list (9.4): a field of the colour itself with
/// its value on it, whichever of white and black reads better there and how
/// well, and under it the same colour as every tool writes it, each a press
/// away. It was a small label in a grey well before, and the way to "rgb(…)"
/// led over Color Studio.
struct ClipColorDetail: View {
    let ink: NSColor
    let written: String
    let say: (String) -> Void

    private var color: AOMRGB {
        let rgb = ink.usingColorSpace(.sRGB) ?? .black
        return AOMRGB(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            field
            VStack(spacing: 0) {
                ForEach(AOMColorFormat.allCases) { row($0) }
            }
        }
    }

    private var field: some View {
        let white = AOMColorMath.contrast(AOMRGB(1, 1, 1), color), black = AOMColorMath.contrast(AOMRGB(0, 0, 0), color)
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        return HStack(alignment: .lastTextBaseline, spacing: AOMSpace.x3) {
            Text(written.uppercased()).font(AOMFont.greeting).textSelection(.enabled)
            Spacer(minLength: 0)
            Text(white >= black ? "White text \(white, specifier: "%.1f"):1" : "Black text \(black, specifier: "%.1f"):1")
                .font(AOMFont.callout.weight(.medium))
                .help("How well \(white >= black ? "white" : "black") words read on it. 4.5:1 is enough for body text.")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(white >= black ? Color.white : Color.black)
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, minHeight: AOMSize.tileMin, alignment: .bottomLeading)
        .background(Color(nsColor: ink), in: shape)
        .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
        .accessibilityElement(children: .combine)
    }

    private func row(_ format: AOMColorFormat) -> some View {
        let text = format.text(color)
        return Button {
            guard !PresetManager.isUIPreview else { return }
            AOMPlainText.write(text)
            say(text)
        } label: {
            HStack(spacing: AOMSpace.x3) {
                Text(format.title).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    .frame(width: AOMSpace.x8 * 2, alignment: .leading)
                Text(text).aomText(AOMFont.mono, AOMColor.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "doc.on.doc").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(minHeight: AOMSize.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("Copy as \(format.title)")
        .accessibilityLabel("Copy \(format.title), \(text)")
    }
}
