import AOMCore
import SwiftUI

/// Today's lead (9.24): what is on or next in large type, with how long there
/// is, and the rest of the day as plain lines under it. A day with room left in
/// it has the next hours' weather there. Nothing here is a control but the
/// lines themselves, which open what they name.
struct AOMTodayNext<Live: View>: View {
    let rows: [AOMBoardItem]
    let ends: [String: Date]
    let now: Date
    let hasLive: Bool
    @Binding var showsWholeDay: Bool
    /// nil where there is nothing to open.
    let opener: (AOMBoardItem) -> (() -> Void)?
    let actions: (AOMBoardItem) -> (@MainActor () -> [AOMBarAction])?
    /// Offered while AOM can't read the calendar.
    let showCalendar: (() -> Void)?
    @ViewBuilder let live: Live
    @ObservedObject private var weather = MenuBarWeather.shared
    @Environment(\.aomReduceMotion) private var reduceMotion

    /// Lines under the lead before "more".
    static var limit: Int { 4 }

    var body: some View {
        let lead = AOMTodayLead.of(rows, ends: ends, now: now)
        let others = rows.filter { $0.status != .waiting && $0.id != lead?.item.id }
        let ahead = others.filter { $0.status != .past }
        let shown = showsWholeDay ? others : Array(ahead.prefix(Self.limit))
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if hasLive { VStack(spacing: 0) { live }.padding(.horizontal, -AOMSpace.x2) }
            if let lead { leadLine(lead) } else { nothing }
            if !shown.isEmpty {
                VStack(spacing: 0) {
                    ForEach(shown) { item in AOMBoardRow(item: item, now: now, dense: true, open: opener(item), actions: actions(item)) }
                }
                // A line's own margin stands outside, so its words begin under the title.
                .padding(.horizontal, -AOMSpace.x2)
            }
            if ahead.count < 2 { forecast(days: ahead.isEmpty && lead == nil) }
            footer(more: others.count - min(ahead.count, Self.limit))
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.count + (lead == nil ? 0 : 1), "live": hasLive])
#endif
    }

    private func leadLine(_ lead: AOMTodayLead) -> some View {
        let item = lead.item, open = opener(item)
        let words = VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                Circle().fill(AOMTint.Day(item.kind).color).frame(width: AOMIcon.dot, height: AOMIcon.dot).accessibilityHidden(true)
                Text(item.status == .now ? "Now" : item.status == .due ? "Due" : "Next").aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x2)
                Text(lead.when).aomText(AOMFont.metricLarge, AOMColor.text).fixedSize()
            }
            Text(item.title).aomText(AOMFont.hero, AOMColor.text).lineLimit(2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            // How far off a day is stands over it already.
            let detail = [lead.span, item.detail == lead.when ? "" : item.detail].filter { !$0.isEmpty }.joined(separator: AOMMeta.separator)
            if !detail.isEmpty { Text(detail).aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        return HStack(alignment: .bottom, spacing: AOMSpace.x2) {
            Group {
                if let open { Button(action: open) { words }.buttonStyle(AOMPressStyle()) } else { words }
            }
            .help([item.title, item.detail].filter { !$0.isEmpty }.joined(separator: AOMMeta.separator))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([item.status == .now ? "Now" : "Next", item.title, lead.span, item.detail, lead.when].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.aomIf(open != nil, .isButton))
            // 9.8: a file to come back to has Done on its line.
            if let actions = actions(item) { AOMRowActions(target: "File", symbols: Array(actions().prefix(1)), actions: actions) }
        }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(AOMTodayBoard.nothingLeft(rows)).aomText(AOMFont.hero, AOMColor.text).fixedSize(horizontal: false, vertical: true)
            if let reading = weather.forToday, let outlook = outlook(reading) {
                Text(outlook).aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func outlook(_ reading: WeatherReading) -> String? {
        let hour = AOMDayRibbon.hour(now, day: now)
        return WeatherTimeline.outlook(AOMSkyNow(weather, at: now, hour: hour).hours, now: hour, code: reading.code)
    }

    /// The next hours, and on a free day the days after it as well.
    @ViewBuilder private func forecast(days: Bool) -> some View {
        if let reading = weather.forToday {
            let hours = AOMSkyNow.ahead(reading, in: weather.city, at: now)
            if hours.count > 1 { AOMHourStrip(reading: reading, hours: hours).padding(.top, AOMSpace.x1) }
            let today = AOMSkyNow.days([], in: weather.city, at: now).today
            let tomorrow = AOMSkyNow.nextDay(today)
            let next = AOMSkyNow.afterToday(reading.days ?? [], in: weather.city, at: now).prefix(Self.daysAhead)
            if days, !next.isEmpty {
                VStack(spacing: AOMSpace.x1) {
                    ForEach(Array(next), id: \.date) { day($0, isTomorrow: $0.date == tomorrow) }
                }
                    .padding(.top, AOMSpace.x1)
            }
        }
    }

    private static var daysAhead: Int { 3 }

    private func day(_ day: WeatherDay, isTomorrow: Bool) -> some View {
        let name = isTomorrow ? "Tomorrow" : AOMFormatters.date("yyyy-MM-dd", timeZone: .current).date(from: day.date)?
            .formatted(.dateTime.weekday(.wide)) ?? day.date
        let rain = day.rain ?? 0
        return HStack(spacing: AOMSpace.x2) {
            Text(name).aomText(AOMFont.body, AOMColor.text)
            Spacer(minLength: AOMSpace.x2)
            if rain >= AOMHourStrip.rainFrom { Text("\(rain)%").aomText(AOMFont.callout.monospacedDigit(), AOMColor.blueText) }
            WeatherGlyph(code: day.code, isDay: true, size: AOMDisplaySize.hourGlyph).frame(width: AOMSpace.x6, height: AOMSpace.x5)
            // Every line's figures stand under one another.
            Text("\(AOMSkyNow.degrees(day.low)) to \(AOMSkyNow.degrees(day.high))").aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
                .frame(width: AOMSize.boardTime + AOMSpace.x3, alignment: .trailing)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(MenuBarWeather.describe(code: day.code)), \(AOMSkyNow.degrees(day.low)) to \(AOMSkyNow.degrees(day.high))"
            + (rain >= AOMHourStrip.rainFrom ? ", \(rain)% chance of rain" : ""))
    }

    @ViewBuilder private func footer(more: Int) -> some View {
        if more > 0 || showCalendar != nil {
            HStack(spacing: AOMSpace.x2) {
                if more > 0 {
                    AOMCardLink(showsWholeDay ? "Show Less" : "\(more) More", symbol: showsWholeDay ? "chevron.up" : "chevron.down") {
                        withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsWholeDay.toggle() }
                    }
                }
                if let showCalendar {
                    AOMCardLink("Show Your Calendar…", action: showCalendar)
                        .help("AOM reads your calendars on this Mac only, and only once you allow it")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, -AOMSpace.x2)
        }
    }
}
