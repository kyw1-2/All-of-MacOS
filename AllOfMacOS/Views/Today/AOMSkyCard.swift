import AOMCore
import SwiftUI

/// 9.0: Today opens on the sky at this hour — the greeting and the date, the
/// weather, what comes next, and the day along the bottom: what is planned
/// over the weather it happens in. The sky is as dark and as cloudy as the one
/// outside. The one hero of the page; everything under it is a plain card.
struct AOMSkyCard: View {
    let now: Date
    let greeting: String
    /// "4 modules on", "Paused": the engine in words.
    let status: String
    let isRunning: Bool
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    let next: AOMBoardItem?
    let open: (AOMBoardItem) -> Void
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var showsForecast = false

    var body: some View {
        let moment = AOMSkyNow(weather, at: now, hour: nowHour)
        VStack(alignment: .leading, spacing: AOMSpace.x5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: AOMSpace.x6) {
                    words
                    Spacer(minLength: 0)
                    conditions(moment, compact: false).padding(.top, AOMSpace.x1)
                    Spacer(minLength: 0)
                    if let next { nextButton(next) }
                }
                HStack(alignment: .top, spacing: AOMSpace.x4) {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        words
                        conditions(moment, compact: true)
                    }
                    Spacer(minLength: 0)
                    if let next { nextButton(next) }
                }
            }
            AOMSkyDay(blocks: blocks, nowHour: nowHour, hours: moment.hours, reading: moment.reading, well: moment.sky.wellOpacity)
        }
        .foregroundStyle(.white)
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background { AOMSkyBackdrop(sky: moment.sky) }
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.hero, style: .continuous))
        .shadow(color: Self.color(moment.sky.bottom).opacity(0.38), radius: 20, y: 10)
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.sky", ["phase": moment.sky.phase.rawValue, "next": next != nil, "blocks": blocks.count,
                                         "weather": moment.reading != nil, "hours": moment.hours.count])
#endif
    }

    static func color(_ rgb: AOMRGB) -> Color { Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }

    /// Behind a button or a state on the sky: darker than the sky, never
    /// lighter, so the white on it gains.
    static let plate = Color.black.opacity(0.22)
    /// White over the day's well: the column of the hour it is, and what has
    /// passed. AOM90TodayTests keeps the words on both at 4.5:1.
    static let nowLight = 0.16
    static let pastLight = 0.14

    // MARK: Greeting

    private var words: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(greeting).font(AOMFont.greeting).lineLimit(1)
            Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(AOMFont.section)
            Label(status, systemImage: isRunning ? "checkmark.circle.fill" : "pause.circle.fill")
                .font(AOMFont.callout.weight(.medium))
                .padding(.horizontal, AOMSpace.x3)
                .frame(height: AOMFeatureSize.chip)
                .background(Self.plate, in: Capsule())
                .padding(.top, AOMSpace.x2)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Weather

    @ViewBuilder private func conditions(_ moment: AOMSkyNow, compact: Bool) -> some View {
        if let reading = moment.reading {
            Button { showsForecast.toggle() } label: {
                HStack(spacing: compact ? AOMSpace.x2 : AOMSpace.x3) {
                    WeatherGlyph(code: reading.code, isDay: reading.isDay, size: compact ? AOMDisplaySize.glyph : AOMDisplaySize.weatherGlyph)
                        .environment(\.colorScheme, .dark)
                    Text(Self.degrees(reading.temperature)).font(compact ? AOMFont.greeting : AOMFont.temperature)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(MenuBarWeather.describe(code: reading.code)).font(AOMFont.section)
                        Text(Self.range(reading))
                        if !compact, let outlook = WeatherTimeline.outlook(moment.hours, now: nowHour, code: reading.code) { Text(outlook) }
                    }
                    .font(AOMFont.callout.weight(.medium).monospacedDigit())
                }
                .fixedSize()
                .contentShape(Rectangle())
            }
            .buttonStyle(LauncherChipPressStyle())
            .aomPopover(isPresented: $showsForecast, arrowEdge: .bottom) {
                WeatherMenuCard(city: weather.city, reading: weather.current, problem: weather.problem)
            }
            .help("Show the forecast for \(weather.city?.name ?? "your city") (Open-Meteo)")
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows the week")
        } else {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: moment.sky.isSun ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: compact ? AOMDisplaySize.glyph : AOMDisplaySize.weatherGlyph))
                    .symbolRenderingMode(.multicolor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    if let city = weather.city {
                        Text(weather.problem == nil ? "Reading the weather for \(city.name)" : "No weather for \(city.name)").font(AOMFont.section)
                        if let problem = weather.problem { Text(problem.message).font(AOMFont.callout).lineLimit(2) }
                    } else {
                        Button { MenuBarWeather.openCityPicker() } label: {
                            Text("Add Your Weather…").font(AOMFont.headline)
                                .padding(.horizontal, AOMSpace.x4)
                                .frame(height: AOMSpace.x8)
                                .background(Self.plate, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LauncherChipPressStyle())
                        .help("Choose a city. Only its name and place are sent, to Open-Meteo.")
                    }
                }
            }
            .fixedSize()
        }
    }

    /// "H 5°  L −6°  Feels −5°".
    static func range(_ reading: WeatherReading) -> String {
        [reading.high.map { "H \(degrees($0))" }, reading.low.map { "L \(degrees($0))" }, reading.feelsLike.map { "Feels \(degrees($0))" }].compactMap { $0 }.joined(separator: "  ")
    }

    /// A true minus sign, which is as wide as the digits.
    static func degrees(_ value: Double) -> String {
        let whole = Int(value.rounded())
        return (whole < 0 ? "\u{2212}" : "") + "\(abs(whole))°"
    }

    // MARK: Next

    private func nextButton(_ item: AOMBoardItem) -> some View {
        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack {
                    Text(item.status == .now ? "Now" : item.status == .waiting ? "Waiting for you" : "Next")
                    Spacer(minLength: AOMSpace.x2)
                    if let wait = AOMTodayBoard.countdown(to: item, now: now) { Text(wait) }
                }
                .font(AOMFont.callout.weight(.semibold))
                Text(item.timeLabel(now: now)).font(AOMFont.focusNumber)
                Text(item.title).font(AOMFont.headline.weight(.semibold)).lineLimit(1)
                if !item.detail.isEmpty { Text(item.detail).font(AOMFont.callout).lineLimit(1) }
            }
            .padding(AOMSpace.x4)
            .frame(width: AOMSize.skyNext, alignment: .leading)
            .background(Self.plate, in: RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous).strokeBorder(.white.opacity(0.20), lineWidth: 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The weather and the sky at one moment, for Today and the menu bar's panel.
struct AOMSkyNow {
    let reading: WeatherReading?
    /// Today's hours on this Mac's clock.
    let hours: [Int: WeatherHour]
    let sky: AOMDaySky

    @MainActor init(_ weather: MenuBarWeather, at now: Date, hour: Double) {
        let zone = weather.city.flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        reading = weather.current
        hours = WeatherTimeline.hours(weather.current?.timeline ?? [], zone: zone, day: now)
        guard let reading else { sky = .at(hour: hour); return }
        let cover = WeatherTimeline.cover(reading.code)
        // The real sunrise and sunset, where the city is on this Mac's clock.
        if zone.secondsFromGMT(for: now) == TimeZone.current.secondsFromGMT(for: now),
           let rise = WeatherTimeline.hour(of: reading.sunrise), let set = WeatherTimeline.hour(of: reading.sunset), rise < set {
            sky = .at(hour: hour, daylight: rise...set, cover: cover)
        } else {
            sky = .at(hour: hour, cover: cover)
        }
    }
}

/// The menu bar panel's weather: now and the next hours on the same sky.
struct AOMSkyTile: View {
    let now: Date
    let nowHour: Double
    let open: () -> Void
    @ObservedObject private var weather = MenuBarWeather.shared

    private static let ahead = 8

    var body: some View {
        let moment = AOMSkyNow(weather, at: now, hour: nowHour)
        if let reading = moment.reading {
            Button(action: open) {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    HStack(spacing: AOMSpace.x3) {
                        WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.glyph)
                        Text(AOMSkyCard.degrees(reading.temperature)).font(AOMFont.greeting)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(MenuBarWeather.describe(code: reading.code)).font(AOMFont.headline.weight(.semibold))
                            Text(WeatherTimeline.outlook(moment.hours, now: nowHour, code: reading.code) ?? AOMSkyCard.range(reading))
                                .font(AOMFont.callout.monospacedDigit())
                        }
                        Spacer(minLength: 0)
                        if let city = weather.city { Text(city.name).font(AOMFont.callout).lineLimit(1).layoutPriority(-1) }
                    }
                    if let hours = reading.hours, hours.count > 1 {
                        HStack(spacing: 0) {
                            ForEach(Array(hours.prefix(Self.ahead).enumerated()), id: \.offset) { index, hour in
                                VStack(spacing: AOMSpace.x0_5) {
                                    Text(index == 0 ? "Now" : String(hour.time.suffix(5).prefix(2))).font(AOMFont.callout)
                                    WeatherGlyph(code: index == 0 ? reading.code : hour.code, isDay: index == 0 ? reading.isDay : hour.isDay,
                                                 size: AOMDisplaySize.hourGlyph)
                                        .frame(height: AOMSpace.x5)
                                    Text(AOMSkyCard.degrees(index == 0 ? reading.temperature : hour.temperature)).font(AOMFont.metric)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .padding(AOMSpace.x3)
                .background { AOMSkyBackdrop(sky: moment.sky, reach: AOMDaySky.wordsReach) }
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
            .help("Open Today (weather from Open-Meteo)")
            .accessibilityElement(children: .combine)
        }
    }
}

/// The gradient, a little light high up and the stars; a plain card with
/// Increase Contrast. Redrawn once in half a minute at most.
private struct AOMSkyBackdrop: View {
    let sky: AOMDaySky
    /// How far down the sky the card reaches: 1 where a well holds what is at
    /// the bottom, less where words stand on the sky all the way down.
    var reach = 1.0
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        if contrast == .increased {
            AOMSkyCard.color(sky.plain)
        } else {
            LinearGradient(stops: (AOMDaySky.bends.filter { $0 < reach } + [reach]).map {
                               .init(color: AOMSkyCard.color(sky.ground(at: $0)), location: $0 / reach)
                           }, startPoint: .top, endPoint: .bottom)
                .overlay {
                    RadialGradient(colors: [.white.opacity(sky.isSun ? 0.10 : 0.07), .clear], center: UnitPoint(x: 0.5, y: 0),
                                   startRadius: 0, endRadius: 420)
                }
                .overlay { if sky.starlight > 0 { stars } }
                .accessibilityHidden(true)
        }
    }

    /// Only along the top edge, above the type: a star beside a word reads as
    /// a full stop.
    private var stars: some View {
        Canvas { context, size in
            for star in AOMDaySky.stars {
                let spot = CGRect(x: star.x * size.width, y: star.y * AOMSpace.x6, width: star.size, height: star.size)
                context.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.75 * sky.starlight)))
            }
        }
    }
}

/// The day from 06 to 24, a column for each hour: its weather at the foot and
/// what is planned above it, each block as long as it lasts with its name
/// inside or beside it. The hour it is stands on a light column; what has
/// passed is struck through and grey, in the same white ink (N001, N419).
private struct AOMSkyDay: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    let hours: [Int: WeatherHour]
    let reading: WeatherReading?
    let well: Double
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
                        Capsule().fill(.white)
                            .frame(width: AOMSize.skyNow)
                            .shadow(color: .black.opacity(0.35), radius: 2)
                            .offset(x: CGFloat(AOMDayRibbon.x(nowHour, width: Double(width))) - AOMSize.skyNow / 2)
                            .accessibilityLabel("Now, \(AOMDayRibbonView.clock(nowHour))")
                    }
                }
                .frame(height: CGFloat(lanes) * (AOMSize.skyLane + AOMSpace.x1) - AOMSpace.x1)
            }
            HStack(spacing: 0) {
                ForEach(AOMDayRibbon.columns, id: \.self) { hour in
                    // Never a width of its own: a fixed one kept the page as
                    // wide as it was first drawn, past a narrow window's edge.
                    column(hour, shown: step >= AOMSize.skyColumn || hour % 2 == 0 || hour == nowColumn)
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, AOMSpace.x3)
        .background(alignment: .topLeading) {
            if let nowColumn {
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    .fill(.white.opacity(AOMSkyCard.nowLight))
                    .frame(width: max(step, AOMSize.skyColumn) + AOMSpace.x1)
                    .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
                    .offset(x: CGFloat(AOMDayRibbon.x(Double(nowColumn), width: Double(width))) - (max(step, AOMSize.skyColumn) + AOMSpace.x1) / 2)
            }
        }
        .frame(maxWidth: .infinity)
        .background(.black.opacity(well), in: RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous))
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
                .environment(\.colorScheme, .dark)
                .frame(height: AOMSpace.x5)
                Text(shown ? temperature.map(AOMSkyCard.degrees) ?? " " : " ").font(AOMFont.metric)
            }
            Text(shown ? (isNow ? "Now" : String(format: "%02d", hour % 24)) : " ")
                .font(isNow ? AOMFont.callout.weight(.semibold) : AOMFont.callout.monospacedDigit())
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
        return "\(clock), \(MenuBarWeather.describe(code: row.code).lowercased()), \(AOMSkyCard.degrees(row.temperature))\(rain)"
    }

    private func block(_ item: AOMDayRibbon.Placed) -> some View {
        let past = item.block.end <= nowHour
        let words = "\(item.block.title), \(AOMDayRibbonView.clock(item.block.start)) to \(AOMDayRibbonView.clock(item.block.end))\(past ? ", over" : "")"
        let y = CGFloat(item.lane) * (AOMSize.skyLane + AOMSpace.x1)
        return ZStack(alignment: .topLeading) {
            Capsule().fill(past ? .white.opacity(AOMSkyCard.pastLight) : AOMTint.color(AOMTint.skyBlock(item.block.kind)))
                .frame(width: CGFloat(item.width), height: AOMSize.skyLane)
                .offset(x: CGFloat(item.x), y: y)
            if let labelX = item.labelX {
                Text(item.block.title)
                    .font(AOMFont.callout.weight(.semibold))
                    .strikethrough(past)
                    .fixedSize()
                    .frame(height: AOMSize.skyLane)
                    .offset(x: CGFloat(labelX), y: y)
            }
        }
        .help(words)
        .accessibilityElement()
        .accessibilityLabel(words)
    }
}
