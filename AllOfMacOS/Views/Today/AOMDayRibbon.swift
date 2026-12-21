import AOMCore
import SwiftUI

/// 9.0 (redesign spec, Today › day ribbon; Timing's day view, Things 3's
/// Today): the day from 09 to 24 as one band of blocks — classes, events,
/// Focus rounds, recordings, automations — with an accent line at now.
/// Overlaps take a second line. The Today page hides it below 900 pt; the
/// menu bar's Now page draws a short one without labels.
struct AOMDayRibbonView: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    var mini = false

    private var lanes: Int { min(AOMDayRibbon.laneLimit, (blocks.map(\.lane).max() ?? 0) + 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let laneHeight = mini ? (AOMSize.ribbonMini - AOMSpace.x1 * 2) / CGFloat(lanes) : AOMSize.ribbonLane
                ZStack(alignment: .topLeading) {
                    ForEach(blocks) { block in
                        let x = width * AOMDayRibbon.position(block.start)
                        let w = max(AOMSpace.x1, width * (AOMDayRibbon.position(block.end) - AOMDayRibbon.position(block.start)))
                        RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                            .fill(Self.color(block.kind).opacity(0.85))
                            .overlay(alignment: .leading) {
                                if !mini {
                                    Text(block.title)
                                        .font(AOMFont.caption.weight(.medium))
                                        .foregroundStyle(Color.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, AOMSpace.x1)
                                }
                            }
                            .frame(width: w, height: laneHeight - 2)
                            .offset(x: x, y: AOMSpace.x1 + CGFloat(block.lane) * laneHeight)
                            .accessibilityElement()
                            .accessibilityLabel("\(block.title), \(Self.clock(block.start)) to \(Self.clock(block.end))")
                    }
                    if AOMDayRibbon.hours.contains(nowHour) {
                        Rectangle().fill(AOMColor.accent)
                            .frame(width: AOMSize.boardRule)
                            .offset(x: width * AOMDayRibbon.position(nowHour))
                            .accessibilityLabel("Now, \(Self.clock(nowHour))")
                    }
                }
            }
            .frame(height: mini ? AOMSize.ribbonMini : AOMSpace.x1 * 2 + AOMSize.ribbonLane * CGFloat(max(1, lanes)))
            .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMColor.group))
            if !mini {
                GeometryReader { geometry in
                    ForEach(AOMDayRibbon.ticks, id: \.self) { tick in
                        Text(String(format: "%02d", tick))
                            .font(AOMFont.caption.monospacedDigit())
                            .foregroundStyle(AOMColor.textGuide)
                            .fixedSize()
                            .offset(x: geometry.size.width * AOMDayRibbon.position(Double(tick))
                                        - (tick == AOMDayRibbon.ticks.last ? AOMSpace.x5 : 0))
                    }
                }
                .frame(height: AOMSpace.x4)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today from 09 to 24")
    }

    /// Context colours name the kind: classes blue, focus green, everything
    /// else in the day's warm tone; recordings red; automations grey.
    static func color(_ kind: AOMRibbonBlock.Kind) -> Color {
        func rgb(_ context: AOMContextKind) -> Color {
            let c = context.rgb
            return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
        }
        switch kind {
        case .classwork: return rgb(.classwork)
        case .focus: return rgb(.build)
        case .event: return rgb(.everyday)
        case .recording: return AOMColor.recording
        case .automation: return AOMColor.paused
        }
    }

    static func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60)
    }
}
