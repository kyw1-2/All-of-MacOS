import AOMCore
import SwiftUI

/// The weather in Today's headline: the symbol, the temperature and what it is
/// like, over the day's range and the city (9.24: a capsule with a figure
/// said neither). A press shows the hours and the week. With no city it offers
/// to choose one.
struct AOMWeatherChip: View {
    @ObservedObject private var weather = MenuBarWeather.shared
    @State private var showsForecast = false

    var body: some View {
        if let reading = weather.forToday {
            let words = MenuBarWeather.describe(code: reading.code)
            Button { showsForecast.toggle() } label: {
                HStack(spacing: AOMSpace.x3) {
                    WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.glyph)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                            Text(AOMSkyNow.degrees(reading.temperature)).aomText(AOMFont.display, AOMColor.text)
                            Text(words).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                        }
                        Text([range(reading), weather.city?.name].compactMap { $0 }.joined(separator: AOMMeta.separator))
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    }
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMPressStyle())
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

extension AOMWeatherChip {
    /// "H −4°  L −11°"; how it feels is in the forecast.
    private func range(_ reading: WeatherReading) -> String? {
        let parts = [reading.high.map { "H \(AOMSkyNow.degrees($0))" }, reading.low.map { "L \(AOMSkyNow.degrees($0))" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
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
            .buttonStyle(AOMPressStyle())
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
            .buttonStyle(AOMPressStyle())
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

    func ahead(_ city: WeatherCity?, at now: Date) -> [WeatherHour] {
        reading.map { Self.ahead($0, in: city, at: now) } ?? []
    }

    /// Pure. 9.3.1: a reading is shown for half an hour, and longer without a
    /// network, and the hour it was taken in stayed "Now": at ten past three
    /// the next one said 15.
    static func ahead(_ hours: [WeatherHour], zone: TimeZone, now: Date) -> [WeatherHour] {
        let current = hourKey(zone: zone, now: now)
        return Array(hours.drop { String($0.time.prefix(13)) < current })
    }

    /// "2026-12-22T14" there, as the forecast writes it.
    static func hourKey(zone: TimeZone, now: Date) -> String {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = zone
        let parts = clock.dateComponents([.year, .month, .day, .hour], from: now)
        return String(format: "%04d-%02d-%02dT%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0)
    }

    /// 9.6.2: whether an hour of the forecast is the one it is there, and the
    /// reading still tells what it is like now. After a day without a network
    /// yesterday's degrees stood under "Now".
    static func isNow(_ hour: WeatherHour, _ reading: WeatherReading, in city: WeatherCity?, at now: Date) -> (hour: Bool, reading: Bool) {
        let isHour = hour.time.hasPrefix(hourKey(zone: zone(of: city), now: now))
        return (isHour, isHour && abs(now.timeIntervalSince(reading.fetchedAt)) < 5_400)
    }

    /// The days of a forecast from the one it is there.
    static func days(_ days: [WeatherDay], in city: WeatherCity?, at now: Date) -> (days: [WeatherDay], today: String) {
        let today = String(hourKey(zone: zone(of: city), now: now).prefix(10))
        return (Array(days.drop { $0.date < today }), today)
    }

    /// The days after the forecast's today, in its own date strings. The
    /// daily list can begin at tomorrow when today's row is missing; dropping
    /// its first element unconditionally skipped tomorrow and called the day
    /// after it "Tomorrow".
    static func afterToday(_ days: [WeatherDay], in city: WeatherCity?, at now: Date) -> [WeatherDay] {
        let current = self.days(days, in: city, at: now)
        return current.days.filter { $0.date > current.today }
    }

    /// The forecast's date string for the day after `today` ("2027-01-04").
    static func nextDay(_ today: String, calendar: Calendar = .current) -> String? {
        let format = AOMFormatters.date("yyyy-MM-dd", timeZone: calendar.timeZone)
        guard let date = format.date(from: today),
              let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return format.string(from: next)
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

/// The menu bar panel's weather: now, and the next hours on request or, on a
/// day with nothing to come, always.
struct AOMSkyTile: View {
    let moment: AOMSkyNow
    let now: Date
    var alwaysOpen = false
    @AppStorage("AOMPanelShowsForecast") private var expanded = false
    let open: () -> Void
    @ObservedObject private var weather = MenuBarWeather.shared

    var body: some View {
        if let reading = moment.reading {
            let hours = moment.ahead(weather.city, at: now), showsHours = (alwaysOpen || expanded) && hours.count > 1
            let outlook = showsHours ? WeatherTimeline.outlook(moment.hours, now: moment.hour, code: reading.code) : nil
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x2) {
                    Button(action: open) {
                        HStack(spacing: AOMSpace.x2) {
                            WeatherGlyph(code: reading.code, isDay: reading.isDay, size: AOMDisplaySize.hourGlyph)
                            Text(AOMSkyNow.degrees(reading.temperature)).aomText(AOMFont.headline, AOMColor.text)
                            Text(MenuBarWeather.describe(code: reading.code)).aomText(AOMFont.body, AOMColor.text)
                            Spacer(minLength: 0)
                            if let last = outlook ?? weather.city?.name {
                                Text(last).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).layoutPriority(-1)
                            }
                        }
                        .lineLimit(1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help([weather.city?.name, AOMSkyNow.range(reading), "Open Today (weather from Open-Meteo)"].compactMap { $0 }.joined(separator: ". "))
                    if hours.count > 1, !alwaysOpen {
                        AOMIconButton(expanded ? "chevron.up" : "chevron.down", label: expanded ? "Hide Hourly Forecast" : "Show Hourly Forecast") {
                            expanded.toggle()
                        }
                    }
                }
                if showsHours { AOMHourStrip(reading: reading, hours: hours) }
            }
            .padding(.horizontal, AOMSpace.x2)
        }
    }
}

/// The next hours side by side: the hour, the sky and the temperature, and the
/// chance of rain where there is one.
struct AOMHourStrip: View {
    let reading: WeatherReading
    let hours: [WeatherHour]

    static let count = 8
    /// A chance worth a figure.
    static let rainFrom = 20

    var body: some View {
        let shown = Array(hours.prefix(Self.count)), isWet = shown.contains { ($0.rain ?? 0) >= Self.rainFrom }
        HStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, hour in
                // Now is the reading itself, as it says above.
                let (isNow, isRead) = index == 0 ? AOMSkyNow.isNow(hour, reading, in: MenuBarWeather.shared.city, at: Date()) : (false, false)
                let rain = hour.rain ?? 0
                let code = isRead ? reading.code : hour.code, degrees = AOMSkyNow.degrees(isRead ? reading.temperature : hour.temperature)
                let clock = String(hour.time.suffix(5).prefix(2))
                VStack(spacing: AOMSpace.x0_5) {
                    Text(isNow ? "Now" : clock).aomText(AOMFont.callout.monospacedDigit(), isNow ? AOMColor.text : AOMColor.textGuide)
                    WeatherGlyph(code: code, isDay: isRead ? reading.isDay : hour.isDay, size: AOMDisplaySize.hourGlyph)
                        .frame(height: AOMSpace.x5)
                    Text(degrees).aomText(AOMFont.metric, AOMColor.text)
                    if isWet {
                        Text(rain >= Self.rainFrom ? "\(rain)%" : " ").aomText(AOMFont.callout.monospacedDigit(), AOMColor.blueText)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel((isNow ? "Now" : clock + ":00") + ", \(MenuBarWeather.describe(code: code)), \(degrees)"
                    + (rain >= Self.rainFrom ? ", \(rain)% chance of rain" : ""))
            }
        }
    }
}
