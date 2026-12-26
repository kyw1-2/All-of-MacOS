import AOMCore
import SwiftUI

/// The weather in Today's headline (9.4): a symbol and the temperature on one
/// small button. A press shows the hours and the week. With no city it offers
/// to choose one, just as small.
struct AOMWeatherChip: View {
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var showsForecast = false

    var body: some View {
        if let reading = weather.forToday {
            let words = MenuBarWeather.describe(code: reading.code)
            Button { showsForecast.toggle() } label: {
                HStack(spacing: AOMSpace.x1) {
                    WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.hourGlyph)
                    Text(AOMSkyNow.degrees(reading.temperature)).font(AOMFont.metric)
                }
            }
            .buttonStyle(AOMSoftButtonStyle())
            .fixedSize()
            .aomPopover(isPresented: $showsForecast, arrowEdge: .bottom) {
                WeatherMenuCard(city: weather.city, reading: weather.current, problem: weather.problem)
            }
            .help("\(words). \(AOMSkyNow.range(reading)). Show the forecast for \(weather.city?.name ?? "your city") (Open-Meteo)")
            .accessibilityLabel("Weather: \(words), \(AOMSkyNow.degrees(reading.temperature))")
            .accessibilityHint("Shows the hours and the week")
        } else if weather.showsInToday, weather.city == nil {
            AOMCardLink("Add Weather…", symbol: nil) { MenuBarWeather.openCityPicker() }
                .help("Choose a city. Only its name and place are sent, to Open-Meteo.")
        }
    }
}

/// What it is like outside, on a sky: the symbol, the temperature and, where
/// there is room, words. A press shows the week. With no city it offers the
/// one button that chooses it.
struct AOMSkyConditions: View {
    let moment: AOMSkyNow
    let words: Bool
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var showsForecast = false

    var body: some View {
        if !weather.showsInToday {
            EmptyView()
        } else if let reading = moment.reading {
            Button { showsForecast.toggle() } label: {
                HStack(spacing: AOMSpace.x3) {
                    WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.glyph)
                        .environment(\.colorScheme, .dark)
                    Text(AOMSkyNow.degrees(reading.temperature)).font(AOMFont.greeting.monospacedDigit())
                    if words {
                        VStack(alignment: .leading, spacing: 1) {
                            Text([MenuBarWeather.describe(code: reading.code), moment.nextSun?.lowercased()].compactMap { $0 }.joined(separator: ", "))
                                .font(AOMFont.section)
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
    let resized: () -> Void
    @AppStorage("AOMPanelShowsForecast") private var expanded = false
    let open: () -> Void
    @ObservedObject private var weather = MenuBarWeather.shared

    private static let ahead = 8

    var body: some View {
        let moment = AOMSkyNow(weather, at: now, hour: nowHour)
        if let reading = moment.reading {
            let hours = AOMSkyNow.ahead(reading, in: weather.city, at: now)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x2) {
                    Button(action: open) {
                        HStack(spacing: AOMSpace.x2) {
                            WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.hourGlyph)
                            Text(AOMSkyNow.degrees(reading.temperature)).aomText(AOMFont.headline, AOMColor.text)
                            Text(MenuBarWeather.describe(code: reading.code)).aomText(AOMFont.body, AOMColor.text)
                            Spacer(minLength: 0)
                            if let city = weather.city { Text(city.name).aomText(AOMFont.callout, AOMColor.textGuide).layoutPriority(-1) }
                        }
                        .lineLimit(1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open Today (weather from Open-Meteo)")
                    if hours.count > 1 {
                        AOMIconButton(expanded ? "chevron.up" : "chevron.down", label: expanded ? "Hide Hourly Forecast" : "Show Hourly Forecast") {
                            expanded.toggle()
                        }
                    }
                }
                if expanded && hours.count > 1 {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        Text(WeatherTimeline.outlook(moment.hours, now: nowHour, code: reading.code) ?? AOMSkyNow.range(reading))
                            .font(AOMFont.callout.monospacedDigit())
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
                    .environment(\.colorScheme, .dark)
                    .foregroundStyle(.white)
                    .padding(AOMSpace.x3)
                    .background { AOMSkyBackdrop(sky: moment.sky) }
                    .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .onChange(of: expanded && hours.count > 1) { _, _ in resized() }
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
