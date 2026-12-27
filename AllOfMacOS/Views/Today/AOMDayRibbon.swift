import AOMCore
import SwiftUI

/// The day from 06 to 24 as one short band of coloured blocks with a line at
/// now — the menu bar's Now page. Today opens on the full one
/// (`AOMDayRulerView`); both read `AOMDayRibbon`. VoiceOver reads it as one
/// sentence: the lines above it name the next things (9.2).
struct AOMDayRibbonView: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double

    private var lanes: Int { min(AOMDayRibbon.laneLimit, (blocks.map(\.lane).max() ?? 0) + 1) }

    /// Keep even a short event at midnight inside the axis.
    static func offset(hour: Double, width: CGFloat, mark: CGFloat) -> CGFloat {
        min(max(0, width - mark), width * AOMDayRibbon.position(hour))
    }

    var body: some View {
        VStack(spacing: AOMSpace.x0_5) {
            band
            HStack(spacing: 0) {
                ForEach([6, 12, 18, 24], id: \.self) { hour in
                    if hour != 6 { Spacer(minLength: 0) }
                    Text(String(format: "%02d", hour))
                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AOMDayRibbon.summary(blocks, nowHour: nowHour) ?? "")
        .accessibilityHidden(blocks.isEmpty)
    }

    private var band: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let laneHeight = (AOMSize.ribbonMini - AOMSpace.x1 * 2) / CGFloat(lanes)
            ZStack(alignment: .topLeading) {
                ForEach(blocks) { block in
                    let w = min(width, max(AOMSpace.x1, width * (AOMDayRibbon.position(block.end) - AOMDayRibbon.position(block.start))))
                    let x = Self.offset(hour: block.start, width: width, mark: w)
                    Capsule()
                        .fill(AOMTint.Day(block.kind).color.opacity(block.end <= nowHour ? 0.4 : 1))
                        .frame(width: w, height: laneHeight - 2)
                        .offset(x: x, y: AOMSpace.x1 + CGFloat(block.lane) * laneHeight)
                }
                if AOMDayRibbon.hours.contains(nowHour) {
                    Capsule().fill(AOMColor.text)
                        .frame(width: AOMSize.boardRule)
                        .offset(x: Self.offset(hour: nowHour, width: width, mark: AOMSize.boardRule))
                }
            }
        }
        .frame(height: AOMSize.ribbonMini)
    }

    static func clock(_ hour: Double) -> String { AOMDayRibbon.clock(hour) }
}
