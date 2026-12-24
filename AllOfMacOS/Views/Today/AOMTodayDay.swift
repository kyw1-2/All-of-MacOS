import AOMCore
import AppKit
import SwiftUI

/// The day from 06 to 24, a column for each hour: its weather at the foot and
/// what is planned above it, each block as long as it lasts with its name
/// inside or beside it. The hour it is stands on a grey column; what has
/// passed is struck through and grey (N001, N419). Off until it is turned on
/// in Customize Today.
struct AOMTodayDayCard: View {
    private let source = AOMTodaySource.shared
    private let weather = MenuBarWeather.shared
    @StateObject private var observation = AOMPageObservation([AOMTodaySource.shared.aomChanges, MenuBarWeather.shared.aomChanges])

    var body: some View {
        AOMBentoCard("The Day") {
            AOMPageTimeline(every: 60) { context in
                let moment = AOMSkyNow(weather, at: context.date, hour: source.nowHour(context.date))
                AOMTodayDay(blocks: source.ribbon(now: context.date), nowHour: moment.hour, hours: moment.hours, reading: moment.reading)
            }
        }
        .aomObserving(observation)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.day", ["events": source.events.count, "weather": weather.forToday != nil])
#endif
    }
}

private struct AOMTodayDay: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    let hours: [Int: WeatherHour]
    let reading: WeatherReading?
    @State private var width: CGFloat = 960

    private var showsWeather: Bool { !hours.isEmpty }
    private var today: Bool { AOMDayRibbon.hours.contains(nowHour) }
    private var nowColumn: Int? { today ? Int(nowHour.rounded()) : nil }

    /// The width of a block's name in the font it is drawn in.
    private static func nameWidth(_ name: String) -> Double {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
        return Double((name as NSString).size(withAttributes: [.font: font]).width.rounded(.up)) + 1
    }

    var body: some View {
        let placed = AOMDayRibbon.place(blocks, width: Double(width), labelWidth: Self.nameWidth)
        let lanes = (placed.map(\.lane).max() ?? -1) + 1
        let step = width / CGFloat(AOMDayRibbon.columns.count)
        VStack(spacing: AOMSpace.x2) {
            if lanes > 0 {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(placed) { block($0) }
                    if today {
                        let x = AOMDayRibbon.x(nowHour, width: Double(width))
                        let lane = AOMSize.dayLane + AOMSpace.x1
                        ZStack(alignment: .topLeading) {
                            Color.clear
                            ForEach(AOMDayRibbon.nowLanes(placed, at: x), id: \.lowerBound) { run in
                                Capsule().fill(AOMColor.text)
                                    .frame(width: AOMSize.dayNow, height: CGFloat(run.count) * lane - AOMSpace.x1)
                                    .offset(x: CGFloat(x) - AOMSize.dayNow / 2, y: CGFloat(run.lowerBound) * lane)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityLabel("Now, \(AOMDayRibbonView.clock(nowHour))")
                    }
                }
                .frame(height: CGFloat(lanes) * (AOMSize.dayLane + AOMSpace.x1) - AOMSpace.x1)
            }
            HStack(spacing: 0) {
                ForEach(AOMDayRibbon.columns, id: \.self) { hour in
                    // Never a width of its own: a fixed one kept the page as
                    // wide as it was first drawn, past a narrow window's edge.
                    column(hour, shown: step >= AOMSize.dayColumn || hour % 2 == 0 || hour == nowColumn)
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, AOMSpace.x2)
        .background(alignment: .topLeading) {
            if let nowColumn {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .fill(AOMColor.sunken)
                    .frame(width: max(step, AOMSize.dayColumn) + AOMSpace.x1)
                    .offset(x: CGFloat(AOMDayRibbon.x(Double(nowColumn), width: Double(width))) - (max(step, AOMSize.dayColumn) + AOMSpace.x1) / 2)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { if abs($0 - width) > 0.5 { width = $0 } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today from 06 to 24")
    }

    private func column(_ hour: Int, shown: Bool) -> some View {
        let isNow = hour == nowColumn
        let row = hours[hour]
        let code = isNow ? reading?.code ?? row?.code : row?.code
        let temperature = isNow ? reading?.temperature ?? row?.temperature : row?.temperature
        return VStack(spacing: AOMSpace.x1) {
            if showsWeather {
                Group {
                    if shown, let code { WeatherGlyph(code: code, isDay: isNow ? reading?.isDay ?? true : row?.isDay ?? true, size: AOMDisplaySize.hourGlyph) }
                }
                .frame(height: AOMSpace.x5)
                Text(shown ? temperature.map(AOMSkyNow.degrees) ?? " " : " ").aomText(AOMFont.metric, AOMColor.text)
            }
            Text(shown ? (isNow ? "Now" : String(format: "%02d", hour % 24)) : " ")
                .aomText(isNow ? AOMFont.callout.weight(.semibold) : AOMFont.callout.monospacedDigit(), isNow ? AOMColor.text : AOMColor.textGuide)
                .strikethrough(shown && !isNow && Double(hour) < nowHour)
        }
        .lineLimit(1)
        .fixedSize()
        .help(tip(hour, row))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tip(hour, row))
        .accessibilityHidden(!shown)
    }

    private func tip(_ hour: Int, _ row: WeatherHour?) -> String {
        let clock = String(format: "%02d:00", hour % 24)
        guard let row else { return clock }
        let rain = row.rain.map { $0 >= 20 ? ", \($0)% chance of rain" : "" } ?? ""
        return "\(clock), \(MenuBarWeather.describe(code: row.code).lowercased()), \(AOMSkyNow.degrees(row.temperature))\(rain)"
    }

    private func block(_ item: AOMDayRibbon.Placed) -> some View {
        let past = item.block.end <= nowHour
        let words = "\(item.block.title), \(AOMDayRibbonView.clock(item.block.begins)) to \(AOMDayRibbonView.clock(item.block.ends))\(past ? ", over" : "")"
        let y = CGFloat(item.lane) * (AOMSize.dayLane + AOMSpace.x1)
        return ZStack(alignment: .topLeading) {
            Capsule().fill(past ? AOMColor.sunken : AOMTint.Day(item.block.kind).color)
                .frame(width: CGFloat(item.width), height: AOMSize.dayLane)
                .offset(x: CGFloat(item.x), y: y)
            if let labelX = item.labelX {
                Text(item.block.title)
                    .aomText(AOMFont.callout.weight(.semibold), past ? AOMColor.textGuide : item.labelInside ? .white : AOMColor.text)
                    .strikethrough(past)
                    .fixedSize()
                    .frame(height: AOMSize.dayLane)
                    .offset(x: CGFloat(labelX), y: y)
            }
        }
        .help(words)
        .accessibilityElement()
        .accessibilityLabel(words)
    }
}
