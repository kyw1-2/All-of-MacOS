import AOMCore
import SwiftUI

/// 9.5: the brightness of every display, as the volume has its tile. Small, it
/// tells the level and a press opens the page with the displays.
struct AOMBrightnessTileHost: View {
    let spec: AOMTileSpec
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @ObservedObject private var all = AOMAllBrightness.shared

    var body: some View {
        AOMTileView(spec: spec, state: Self.state(all.figure, count: all.count, isKnown: all.level != nil), editing: editing, resize: resize, remove: remove, actions: actions)
            .onAppear { all.read() }
    }

    static func state(_ figure: String, count: Int, isKnown: Bool) -> AOMTileState {
        AOMTileState(title: "Brightness", subtitle: figure, symbol: "sun.max.fill", isOn: nil, value: figure, isEnabled: isKnown,
                     reason: isKnown ? nil : "No display", run: { AOMTileSettings.of("brightness").open() })
    }
}

/// The slider, wide or large.
struct AOMBrightnessTile: View {
    let large: Bool
    @ObservedObject private var all = AOMAllBrightness.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
                Text("Brightness").aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                Spacer(minLength: 0)
                Text(all.figure).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).accessibilityHidden(true)
            }
            .lineLimit(1)
            if large {
                Text(all.count == 1 ? "This display" : "\(all.count) displays together").aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(2)
                Spacer(minLength: 0)
            }
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "sun.max.fill").foregroundStyle(AOMColor.textGuide).frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea).accessibilityHidden(true)
                Slider(value: Binding(get: { all.level ?? 0 }, set: { all.set($0) }), in: 0...1) { isHeld in
                    // Something else may have changed a level since.
                    if isHeld { all.read() }
                }
                    .controlSize(.small)
                    .disabled(all.level == nil)
                    .accessibilityLabel("Brightness of all displays")
                    .accessibilityValue(all.figure)
            }
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: large ? .topLeading : .leading)
        .aomPanelTile()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Brightness")
    }
}
