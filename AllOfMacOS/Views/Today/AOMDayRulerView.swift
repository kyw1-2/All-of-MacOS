import AOMCore
import AppKit
import SwiftUI

/// The day from 06 to 24 as a ruler (9.4). On it stand what is planned, the
/// app each part of the day went to (only with Time Tracking on), and what was
/// captured and copied. A line stands at now; drag it, or press ← and →, to
/// look back, and the row over this shows what was made by then.
struct AOMDayRulerView: View {
    let now: Date
    let marks: [AOMMadeMark]
    /// The hour looked back at; nil at now.
    @Binding var look: Double?
    /// Return, on the ruler.
    let takeFirst: () -> Void

    private let source = AOMTodaySource.shared
    @State private var width: CGFloat = 940
    @FocusState private var focused: Bool
    @Environment(\.aomReduceMotion) private var reduceMotion

    var body: some View {
        day(source.nowHour(now))
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("today.day", ["events": source.events.count, "marks": marks.count])
#endif
    }

    // MARK: The day

    private func day(_ nowHour: Double) -> some View {
        let blocks = source.ribbon(now: now)
        let runs = source.appRuns(now: now)
        let captures = marks.filter { $0.kind == .capture }, clips = marks.filter { $0.kind == .clip }
        let onAxis = AOMDayRibbon.hours.contains(nowHour)
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !blocks.isEmpty { AOMDayPlanLane(blocks: blocks, nowHour: nowHour, width: width) }
            if !runs.isEmpty { AOMDayAppLane(runs: runs, width: width) }
            if !marks.isEmpty {
                AOMDayMadeLane(captures: captures.map { ($0.id, AOMDayRibbon.hour($0.date, day: now)) },
                               clips: clips.map { AOMDayRibbon.hour($0.date, day: now) }, width: width)
            }
            AOMDayScale(nowHour: nowHour, needle: onAxis ? look ?? nowHour : nil, width: width)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { if abs($0 - width) > 0.5 { width = $0 } }
        .overlay(alignment: .topLeading) { if onAxis { needle(nowHour) } }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            focused = true
            look = AOMDayRuler.look(at: AOMDayRuler.hour(at: Double(value.location.x), width: Double(width)), now: nowHour)
        })
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard onAxis else { return .ignored }
            let by = press.modifiers.contains(.shift) ? AOMDayRuler.longStep : AOMDayRuler.step
            look = AOMDayRuler.moved(look ?? nowHour, by: press.key == .leftArrow ? -by : by, now: nowHour)
            return .handled
        }
        .onKeyPress(keys: [.escape], phases: .down) { _ in
            guard look != nil else { return .ignored }
            look = nil
            return .handled
        }
        .onKeyPress(keys: [.return], phases: .down) { _ in takeFirst(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today from 06 to 24")
    }

    /// The line at now, or at the moment looked back at, with its time on the
    /// ruler; a fainter one stays at now meanwhile.
    private func needle(_ nowHour: Double) -> some View {
        let hour = look ?? nowHour
        return ZStack(alignment: .bottomLeading) {
            Color.clear
            if look != nil {
                Capsule().fill(AOMColor.openTick).frame(width: 1).padding(.bottom, AOMSize.dayPill)
                    .offset(x: CGFloat(AOMDayRibbon.x(nowHour, width: Double(width))) - 0.5)
            }
            VStack(spacing: 0) {
                Capsule().fill(AOMColor.text).frame(width: AOMSize.boardRule).frame(maxHeight: .infinity)
                Text(AOMDayRibbon.clock(hour))
                    .aomText(AOMFont.metric, AOMColor.canvas)
                    .frame(width: AOMSize.dayPillWidth, height: AOMSize.dayPill)
                    .background(AOMColor.text, in: Capsule())
            }
            .frame(width: AOMSize.dayPillWidth)
            .overlay(alignment: .bottom) {
                // Which part of the page the arrow keys move.
                if focused { Capsule().inset(by: -AOMSpace.x0_5).strokeBorder(AOMColor.text, lineWidth: 1).frame(width: AOMSize.dayPillWidth, height: AOMSize.dayPill) }
            }
            .offset(x: CGFloat(AOMDayRibbon.x(hour, width: Double(width))) - AOMSize.dayPillWidth / 2)
        }
        .animation(reduceMotion ? nil : AOMMotion.quick, value: look == nil)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Time on the day")
        .accessibilityValue(look == nil ? "Now, \(AOMDayRibbon.clock(nowHour))" : AOMDayRibbon.clock(hour))
        .accessibilityHint("Shows what was made by then")
        .accessibilityAdjustableAction { direction in
            let by = direction == .increment ? AOMDayRuler.step : -AOMDayRuler.step
            look = AOMDayRuler.moved(hour, by: by, now: nowHour)
        }
    }
}

// MARK: - The weather

/// The day's weather hour by hour on its own sky: night, sunrise, day and
/// sunset lie where they are today. It led the page for a while; a page about
/// the Mac has it at the end now, once Customize Today turns it on, and one
/// small button with the week in its headline.
struct AOMTodayWeatherCard: View {
    let now: Date
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var width: CGFloat = 940

    private static let inset = AOMSpace.x5

    var body: some View {
        let moment = AOMSkyNow(weather, at: now, hour: AOMTodaySource.shared.nowHour(now))
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(alignment: .top, spacing: AOMSpace.x5) {
                AOMSkyConditions(moment: moment, words: true)
                Spacer(minLength: 0)
                if let city = weather.city { Text(city.name).font(AOMFont.section).lineLimit(1) }
            }
            VStack(spacing: AOMSpace.x2) {
                if !moment.hours.isEmpty { AOMDayWeatherLane(hours: moment.hours, reading: moment.reading, nowHour: moment.hour, width: width) }
                AOMDayScale(nowHour: moment.hour, needle: nil, width: width, onSky: true)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { if abs($0 - width) > 0.5 { width = $0 } }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Self.inset)
        .padding(.top, AOMSpace.x5)
        .padding(.bottom, AOMSpace.x3)
        .frame(maxWidth: .infinity)
        .background { AOMDayStrip(sun: moment.sun, cover: moment.sky.cover, plain: moment.sky.plain, inset: Self.inset) }
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Weather")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.sky", ["phase": moment.sky.phase.rawValue, "weather": moment.reading != nil])
#endif
    }
}

// MARK: - The sky

/// The whole day's sky from left to right, darker at the foot where the
/// figures are, with the light of sunrise and sunset low in it; one plain
/// colour with Increase Contrast. White type keeps 4.5:1 everywhere on it
/// (`AOM94TodayTests`).
private struct AOMDayStrip: View {
    let sun: ClosedRange<Double>?
    let cover: Double
    let plain: AOMRGB
    let inset: CGFloat
    @Environment(\.aomContrast) private var contrast

    private func color(_ rgb: AOMRGB) -> Color { Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }

    var body: some View {
        if contrast == .increased {
            color(plain)
        } else {
            GeometryReader { geometry in
                let size = geometry.size, day = sun ?? AOMDaySky.daylight
                let clear = 1 - 0.75 * cover
                LinearGradient(stops: AOMDaySky.strip(daylight: day, cover: cover).map {
                    .init(color: color($0.color), location: place($0.hour, in: size.width))
                }, startPoint: .leading, endPoint: .trailing)
                glow(AOMDaySky.sunriseGlow, at: day.lowerBound, in: size).opacity(0.65 * clear)
                glow(AOMDaySky.sunsetGlow, at: day.upperBound, in: size).opacity(0.85 * clear)
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.34), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                stars
            }
            .accessibilityHidden(true)
        }
    }

    /// 0…1 across the card, whose ruler stands `inset` in from both ends.
    private func place(_ hour: Double, in width: CGFloat) -> CGFloat {
        guard width > inset * 2 else { return 0 }
        return (inset + CGFloat(AOMDayRibbon.x(hour, width: Double(width - inset * 2)))) / width
    }

    @ViewBuilder private func glow(_ rgb: AOMRGB, at hour: Double, in size: CGSize) -> some View {
        if AOMDayRibbon.hours.contains(hour) {
            EllipticalGradient(colors: [color(rgb), color(rgb).opacity(0.35), color(rgb).opacity(0)],
                               center: UnitPoint(x: place(hour, in: size.width), y: 0.52), startRadiusFraction: 0, endRadiusFraction: 0.2)
        }
    }

    /// Only over the dark hours, and above the figures.
    private var stars: some View {
        Canvas { context, size in
            for star in AOMDaySky.stars {
                let width = Double(size.width - inset * 2)
                let hour = AOMDayRuler.hour(at: star.x * width, width: width)
                let light = AOMDaySky.at(hour: hour, daylight: sun ?? AOMDaySky.daylight, cover: cover).starlight
                guard light > 0 else { continue }
                let spot = CGRect(x: inset + star.x * (size.width - inset * 2), y: star.y * size.height * 0.4, width: star.size, height: star.size)
                context.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.7 * light)))
            }
        }
    }
}

// MARK: - The lanes

/// What is planned: each thing begins where it does, with its name on it and a
/// dot in its kind's colour, and the darker part of it is as long as it lasts.
private struct AOMDayPlanLane: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    let width: CGFloat

    private static let dot: CGFloat = 7

    private static func nameWidth(_ name: String) -> Double {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
        return Double((name as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + dot + AOMSpace.x1) + 1
    }

    var body: some View {
        let placed = AOMDayRibbon.place(blocks, width: Double(width), nowHour: nowHour, labelWidth: Self.nameWidth)
        let lanes = (placed.map(\.lane).max() ?? 0) + 1
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(placed) { block($0) }
        }
        .frame(height: CGFloat(lanes) * (AOMSize.dayLane + AOMSpace.x1) - AOMSpace.x1)
    }

    private func block(_ item: AOMDayRibbon.Placed) -> some View {
        let past = item.block.end <= nowHour
        let words = "\(item.block.title), \(AOMDayRibbon.clock(item.block.begins)) to \(AOMDayRibbon.clock(item.block.ends))\(past ? ", over" : "")"
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return ZStack(alignment: .leading) {
            AOMColor.sunken
            AOMColor.track.frame(width: CGFloat(item.length)).offset(x: CGFloat(item.from))
            if item.isNamed {
                HStack(spacing: AOMSpace.x1) {
                    Circle().fill(AOMTint.Day(item.block.kind).color).frame(width: Self.dot, height: Self.dot)
                    Text(item.block.title)
                        .aomText(AOMFont.callout.weight(past ? .regular : .semibold), past ? AOMColor.textGuide : AOMColor.text)
                        .fixedSize()
                }
                .padding(.horizontal, AOMDayRibbon.labelPadding)
            }
        }
        .frame(width: CGFloat(item.width), height: AOMSize.dayLane, alignment: .leading)
        .clipShape(shape)
        .offset(x: CGFloat(item.x), y: CGFloat(item.lane) * (AOMSize.dayLane + AOMSpace.x1))
        .help(words)
        .accessibilityElement()
        .accessibilityLabel(words)
    }
}

/// Which app each part of the day went to, with its icon where there is room.
private struct AOMDayAppLane: View {
    let runs: [AOMDayAppRun]
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(runs) { run in
                let x = CGFloat(AOMDayRibbon.x(run.start, width: Double(width)))
                let wide = max(AOMSpace.x1, CGFloat(AOMDayRibbon.x(run.end, width: Double(width))) - x - 1)
                RoundedRectangle(cornerRadius: wide > AOMSpace.x4 ? AOMRadius.control : 2, style: .continuous)
                    .fill(AOMColor.sunken)
                    .overlay(alignment: .leading) {
                        if wide >= AOMSize.dayAppLane + 2, let icon = AppMetadataCache.shared.icon(for: run.bundleID) {
                            Image(nsImage: icon).resizable().interpolation(.high).frame(width: AOMSpace.x4, height: AOMSpace.x4).padding(.leading, 1)
                        }
                    }
                    .frame(width: wide, height: AOMSize.dayAppLane)
                    .offset(x: x)
                    .help("\(run.app), \(AOMDayRibbon.clock(run.start)) to \(AOMDayRibbon.clock(run.end))")
            }
        }
        .frame(height: AOMSize.dayAppLane)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Apps: " + runs.map { "\($0.app) from \(AOMDayRibbon.clock($0.start))" }.joined(separator: ", "))
    }
}

/// What AOM kept, where it happened: captures as their own small pictures,
/// copies as short strokes under them.
private struct AOMDayMadeLane: View {
    let captures: [(id: UUID, hour: Double)]
    let clips: [Double]
    let width: CGFloat

    private var size: CGSize { AOMSize.dayThumb }

    var body: some View {
        let clusters = AOMDayRuler.clusters(captures, width: Double(width), side: Double(size.width))
        let live = Dictionary(CaptureHistory.shared.entries.map { ($0.id, $0) }) { first, _ in first }
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if !clusters.isEmpty {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(clusters) { cluster in
                        picture(live[cluster.id], count: cluster.count)
                            .offset(x: min(max(0, CGFloat(cluster.x) - size.width / 2), max(0, width - size.width)))
                    }
                }
                .frame(height: size.height)
            }
            if !clips.isEmpty {
                Canvas { context, area in
                    for hour in clips where AOMDayRibbon.hours.contains(hour) {
                        let x = CGFloat(AOMDayRibbon.x(hour, width: Double(width)))
                        context.fill(Path(roundedRect: CGRect(x: x - 1, y: 0, width: 2, height: area.height), cornerRadius: 1), with: .color(AOMColor.textSecondary))
                    }
                }
                .frame(height: AOMSpace.x2)
                .help(clips.count == 1 ? "1 copy" : "\(clips.count) copies")
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(captures.count) \(captures.count == 1 ? "capture" : "captures") and \(clips.count) \(clips.count == 1 ? "copy" : "copies") today")
    }

    private func picture(_ entry: CaptureHistoryEntry?, count: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return Group {
            if let entry { CaptureThumbnailView(entry: entry, contentMode: .fill) } else { AOMColor.sunken }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
        .overlay(alignment: .bottomTrailing) {
            if count > 1 {
                Text("\(count)").font(AOMFont.badge.monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 3)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
        }
        .help(count > 1 ? "\(count) captures" : entry?.displayName ?? "")
    }
}

/// Every hour's weather, as The Day has had it.
private struct AOMDayWeatherLane: View {
    let hours: [Int: WeatherHour]
    let reading: WeatherReading?
    let nowHour: Double
    let width: CGFloat

    var body: some View {
        let step = width / CGFloat(AOMDayRibbon.columns.count)
        let now = AOMDayRibbon.hours.contains(nowHour) ? Int(nowHour.rounded()) : nil
        HStack(spacing: 0) {
            ForEach(AOMDayRibbon.columns, id: \.self) { hour in
                column(hour, isNow: hour == now, shown: step >= AOMSize.dayColumn || hour % 2 == 0)
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func column(_ hour: Int, isNow: Bool, shown: Bool) -> some View {
        let row = hours[hour]
        let code = isNow ? reading?.code ?? row?.code : row?.code
        let temperature = isNow ? reading?.temperature ?? row?.temperature : row?.temperature
        return VStack(spacing: AOMSpace.x0_5) {
            Group {
                if shown, let code { WeatherGlyph(code: code, isDay: isNow ? reading?.isDay ?? true : row?.isDay ?? true, size: AOMDisplaySize.hourGlyph) }
            }
            .frame(height: AOMSpace.x5)
            Text(shown ? temperature.map(AOMSkyNow.degrees) ?? " " : " ").font(AOMFont.metric)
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
}

/// The ruler itself: a stroke for each quarter of an hour, a longer one with
/// its figure for each hour. What is still to come is fainter.
private struct AOMDayScale: View {
    let nowHour: Double
    /// Where the line stands: no figure is drawn under its time.
    let needle: Double?
    let width: CGFloat
    /// White on the sky.
    var onSky = false

    /// What has been, and what is still to come.
    private func ink(_ past: Bool) -> Color {
        onSky ? .white.opacity(past ? 1 : 0.6) : past ? AOMColor.text : AOMColor.openTick
    }

    var body: some View {
        let step = width / CGFloat(AOMDayRibbon.columns.count)
        let clear = Double(AOMSize.dayPillWidth / 2 + AOMSpace.x2) / Double(max(1, step))
        Canvas { context, size in
            for quarter in 0...(AOMDayRibbon.columns.count - 1) * 4 {
                let hour = AOMDayRibbon.hours.lowerBound + Double(quarter) / 4, whole = quarter % 4 == 0
                let x = CGFloat(AOMDayRibbon.x(hour, width: Double(width)))
                let past = hour <= nowHour
                context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: whole ? AOMSpace.x2 : AOMSpace.x1)), with: .color(ink(past)))
                guard whole, abs(hour - (needle ?? -9)) > clear, step >= AOMSize.dayColumn || Int(hour) % 2 == 0 else { continue }
                let figure = Text(String(format: "%02d", Int(hour) % 24)).font(past ? AOMFont.metric : AOMFont.callout.monospacedDigit())
                    .foregroundStyle(onSky ? .white : past ? AOMColor.text : AOMColor.textGuide)
                context.draw(figure, at: CGPoint(x: x, y: size.height - AOMSpace.x2), anchor: .center)
            }
        }
        .frame(height: AOMSpace.x2 + AOMSize.dayPill)
        .accessibilityHidden(true)
    }
}
