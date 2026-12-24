import AOMCore
import SwiftUI

/// Today's first line: who it greets, the weather and the time, on the sky at
/// this hour, as dark and as cloudy as the one outside (9.0-p; N014, N023). It
/// was a third of the window, with the day's bar and the next thing in it: the
/// day is a card of its own now (Customize Today), and what comes next is the
/// first list under this.
struct AOMSkyBand: View {
    let now: Date
    let greeting: String
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var showsForecast = false

    var body: some View {
        let moment = AOMSkyNow(weather, at: now, hour: AOMDayRibbon.hour(now, day: now))
        ViewThatFits(in: .horizontal) {
            line(moment, words: true)
            line(moment, words: false)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AOMSpace.x6)
        .frame(maxWidth: .infinity)
        .frame(height: AOMSize.skyBand)
        .background { AOMSkyBackdrop(sky: moment.sky) }
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
        .aomCardShadow()
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.sky", ["phase": moment.sky.phase.rawValue, "weather": moment.reading != nil])
#endif
    }

    /// The greeting, the weather and the time; a narrow window drops what the
    /// weather says in words.
    private func line(_ moment: AOMSkyNow, words: Bool) -> some View {
        HStack(spacing: AOMSpace.x5) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(greeting).font(AOMFont.greeting).lineLimit(1).minimumScaleFactor(0.7)
                Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(AOMFont.section).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            conditions(moment, words: words)
            Spacer(minLength: 0)
            clock(moment)
        }
    }

    /// The time, and when the sun rises or sets next.
    private func clock(_ moment: AOMSkyNow) -> some View {
        VStack(alignment: .trailing, spacing: AOMSpace.x0_5) {
            Text(AOMDayRibbon.clock(of: now)).font(AOMFont.recapNumber)
            if let sun = moment.nextSun { Text(sun).font(AOMFont.callout.weight(.medium).monospacedDigit()) }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    // MARK: Weather

    @ViewBuilder private func conditions(_ moment: AOMSkyNow, words: Bool) -> some View {
        if !weather.showsInToday {
            EmptyView()
        } else if let reading = moment.reading {
            Button { showsForecast.toggle() } label: {
                HStack(spacing: AOMSpace.x3) {
                    WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.glyph)
                        .environment(\.colorScheme, .dark)
                    Text(AOMSkyNow.degrees(reading.temperature)).font(AOMFont.recapNumber)
                    if words {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(MenuBarWeather.describe(code: reading.code)).font(AOMFont.section)
                            Text(WeatherTimeline.outlook(moment.hours, now: moment.hour, code: reading.code) ?? AOMSkyNow.range(reading))
                                .font(AOMFont.callout.weight(.medium).monospacedDigit())
                        }
                    }
                }
                .fixedSize()
                .contentShape(Rectangle())
            }
            .buttonStyle(LauncherChipPressStyle())
            .aomPopover(isPresented: $showsForecast, arrowEdge: .bottom) {
                WeatherMenuCard(city: weather.city, reading: weather.current, problem: weather.problem)
            }
            .help("\(AOMSkyNow.range(reading)). Show the forecast for \(weather.city?.name ?? "your city") (Open-Meteo)")
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows the week")
        } else if let city = weather.city {
            VStack(alignment: .leading, spacing: 1) {
                Text(weather.problem == nil ? "Reading the weather for \(city.name)" : "No weather for \(city.name)").font(AOMFont.section)
                if let problem = weather.problem { Text(problem.message).font(AOMFont.callout).lineLimit(1) }
            }
            .fixedSize()
        } else {
            Button { MenuBarWeather.openCityPicker() } label: {
                Label("Add Your Weather…", systemImage: moment.sky.isSun ? "sun.max" : "moon.stars")
                    .font(AOMFont.headline)
                    .padding(.horizontal, AOMSpace.x3)
                    .frame(height: AOMSpace.x8)
                    // Darker than the sky, never lighter, so the white on it gains.
                    .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(LauncherChipPressStyle())
            .help("Choose a city. Only its name and place are sent, to Open-Meteo.")
            .fixedSize()
        }
    }
}

/// The weather and the sky at one moment, for Today and the menu bar's panel.
struct AOMSkyNow {
    let hour: Double
    let reading: WeatherReading?
    /// Today's hours on this Mac's clock.
    let hours: [Int: WeatherHour]
    let sky: AOMDaySky
    /// Sunrise and sunset, where the city is on this Mac's clock.
    private(set) var sun: ClosedRange<Double>?

    @MainActor init(_ weather: MenuBarWeather, at now: Date, hour: Double) {
        let zone = Self.zone(of: weather.city)
        self.hour = hour
        reading = weather.forToday
        hours = weather.showsInToday ? weather.hours(on: now) : [:]
        guard let reading else { sky = .at(hour: hour); return }
        let cover = WeatherTimeline.cover(reading.code)
        if zone.secondsFromGMT(for: now) == TimeZone.current.secondsFromGMT(for: now),
           let rise = WeatherTimeline.hour(of: reading.sunrise), let set = WeatherTimeline.hour(of: reading.sunset), rise < set {
            sun = rise...set
            sky = .at(hour: hour, daylight: rise...set, cover: cover)
        } else {
            sky = .at(hour: hour, cover: cover)
        }
    }

    private static func zone(of city: WeatherCity?) -> TimeZone { city.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    /// The next hours of a reading for `city`, from the one it is there now.
    static func ahead(_ reading: WeatherReading, in city: WeatherCity?, at now: Date) -> [WeatherHour] {
        ahead(reading.hours ?? [], zone: zone(of: city), now: now)
    }

    /// Pure. 9.3.1: a reading is shown for half an hour, and longer without a
    /// network, and the hour it was taken in stayed "Now": at ten past three
    /// the next one said 15.
    static func ahead(_ hours: [WeatherHour], zone: TimeZone, now: Date) -> [WeatherHour] {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = zone
        let parts = clock.dateComponents([.year, .month, .day, .hour], from: now)
        let current = String(format: "%04d-%02d-%02dT%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0)
        return Array(hours.drop { String($0.time.prefix(13)) < current })
    }

    /// "Sunrise 07:43" before it, "Sunset 17:17" until it.
    var nextSun: String? {
        guard let sun else { return nil }
        if hour < sun.lowerBound { return "Sunrise \(AOMDayRibbonView.clock(sun.lowerBound))" }
        return hour < sun.upperBound ? "Sunset \(AOMDayRibbonView.clock(sun.upperBound))" : nil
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
            let hours = AOMSkyNow.ahead(reading, in: weather.city, at: now)
            Button(action: open) {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    HStack(spacing: AOMSpace.x3) {
                        WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.glyph)
                        Text(AOMSkyNow.degrees(reading.temperature)).font(AOMFont.greeting)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(MenuBarWeather.describe(code: reading.code)).font(AOMFont.headline.weight(.semibold))
                            Text(WeatherTimeline.outlook(moment.hours, now: nowHour, code: reading.code) ?? AOMSkyNow.range(reading))
                                .font(AOMFont.callout.monospacedDigit())
                        }
                        Spacer(minLength: 0)
                        if let city = weather.city { Text(city.name).font(AOMFont.callout).lineLimit(1).layoutPriority(-1) }
                    }
                    if hours.count > 1 {
                        HStack(spacing: 0) {
                            ForEach(Array(hours.prefix(Self.ahead).enumerated()), id: \.offset) { index, hour in
                                VStack(spacing: AOMSpace.x0_5) {
                                    Text(index == 0 ? "Now" : String(hour.time.suffix(5).prefix(2))).font(AOMFont.callout)
                                    WeatherGlyph(code: index == 0 ? reading.code : hour.code, isDay: index == 0 ? reading.isDay : hour.isDay,
                                                 size: AOMDisplaySize.hourGlyph)
                                        .frame(height: AOMSpace.x5)
                                    Text(AOMSkyNow.degrees(index == 0 ? reading.temperature : hour.temperature)).font(AOMFont.metric)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .padding(AOMSpace.x3)
                .background { AOMSkyBackdrop(sky: moment.sky) }
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
            .help("Open Today (weather from Open-Meteo)")
            .accessibilityElement(children: .combine)
        }
    }
}

/// The sky as far down as white type reads on it, a little light high up and
/// the stars; one plain colour with Increase Contrast. Redrawn once in half a
/// minute at most.
private struct AOMSkyBackdrop: View {
    let sky: AOMDaySky
    @Environment(\.aomContrast) private var contrast

    private static let stops = AOMDaySky.bends.filter { $0 < AOMDaySky.wordsReach } + [AOMDaySky.wordsReach]

    private func color(_ rgb: AOMRGB) -> Color { Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }

    var body: some View {
        if contrast == .increased {
            color(sky.plain)
        } else {
            LinearGradient(stops: Self.stops.map { .init(color: color(sky.ground(at: $0)), location: $0 / AOMDaySky.wordsReach) },
                           startPoint: .top, endPoint: .bottom)
                .overlay {
                    RadialGradient(colors: [.white.opacity(AOMDaySky.light), .clear], center: UnitPoint(x: 0.5, y: 0),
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
                let spot = CGRect(x: star.x * size.width, y: star.y * AOMSpace.x5, width: star.size, height: star.size)
                context.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.75 * sky.starlight)))
            }
        }
    }
}
