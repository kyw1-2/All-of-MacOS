import AOMCore
import SwiftUI

/// The day from 06 to 24 as one short band of coloured blocks with a line at
/// now — the menu bar's Now page. Today can show the full one
/// (`AOMTodayDayCard`); both read `AOMDayRibbon`. VoiceOver reads it as one
/// sentence: the lines above it name the next things (9.2).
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
                        .fill(AOMTint.Day(block.kind).color.opacity(block.end <= nowHour ? 0.4 : 1))
                        .frame(width: w, height: laneHeight - 2)
                        .offset(x: x, y: AOMSpace.x1 + CGFloat(block.lane) * laneHeight)
                }
                if AOMDayRibbon.hours.contains(nowHour) {
                    Capsule().fill(AOMColor.text)
                        .frame(width: AOMSize.boardRule)
                        .offset(x: width * AOMDayRibbon.position(nowHour))
                }
            }
        }
        .frame(height: AOMSize.ribbonMini)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AOMDayRibbon.summary(blocks, nowHour: nowHour) ?? "")
        .accessibilityHidden(blocks.isEmpty)
    }

    static func clock(_ hour: Double) -> String { AOMDayRibbon.clock(hour) }
}
