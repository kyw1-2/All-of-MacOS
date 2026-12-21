import AOMCore
import SwiftUI

/// 9.0: the day from 09 to 24 as one short band of coloured blocks with a
/// line at now — the menu bar's Now page. Today draws the full one on its
/// sky (`AOMSkyCard`); both read `AOMDayRibbon`.
struct AOMDayRibbonView: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double

    private var lanes: Int { min(AOMDayRibbon.laneLimit, (blocks.map(\.lane).max() ?? 0) + 1) }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let laneHeight = (AOMSize.ribbonMini - AOMSpace.x1 * 2) / CGFloat(lanes)
            ZStack(alignment: .topLeading) {
                ForEach(blocks) { block in
                    let x = width * AOMDayRibbon.position(block.start)
                    let w = max(AOMSpace.x1, width * (AOMDayRibbon.position(block.end) - AOMDayRibbon.position(block.start)))
                    Capsule()
                        .fill(Self.color(block.kind).opacity(block.end <= nowHour ? 0.4 : 1))
                        .frame(width: w, height: laneHeight - 2)
                        .offset(x: x, y: AOMSpace.x1 + CGFloat(block.lane) * laneHeight)
                        .accessibilityElement()
                        .accessibilityLabel("\(block.title), \(Self.clock(block.start)) to \(Self.clock(block.end))")
                }
                if AOMDayRibbon.hours.contains(nowHour) {
                    Capsule().fill(AOMColor.text)
                        .frame(width: AOMSize.boardRule)
                        .offset(x: width * AOMDayRibbon.position(nowHour))
                        .accessibilityLabel("Now, \(Self.clock(nowHour))")
                }
            }
        }
        .frame(height: AOMSize.ribbonMini)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today from 09 to 24")
    }

    /// The colour of a kind: classes blue, focus indigo, events orange,
    /// recordings red, automations grey. Always beside the block's name.
    static func color(_ kind: AOMRibbonBlock.Kind) -> Color {
        switch kind {
        case .classwork: return AOMTint.blue.bottomColor
        case .focus: return AOMTint.indigo.bottomColor
        case .event: return AOMTint.orange.bottomColor
        case .recording: return AOMColor.recording
        case .automation: return AOMColor.paused
        }
    }

    static func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60)
    }
}
