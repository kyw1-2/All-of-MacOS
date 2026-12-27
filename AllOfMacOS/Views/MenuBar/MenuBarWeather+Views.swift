import AOMCore
import AppKit
import SwiftUI

/// Search a city by name and pick one; only the name typed is sent.
struct WeatherCityPicker: View {
    @ObservedObject var weather: MenuBarWeather
    @State private var query = ""
    @State private var results: [WeatherCity] = []
    @State private var searching = false
    @State private var problem: String?
    @State private var ticket = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Choose the city for the menu bar weather").font(AOMFont.section)
            HStack {
                TextField("City name, e.g. Seoul or 부산", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(search)
                Button("Search", action: search).disabled(query.trimmingCharacters(in: .whitespaces).count < 2 || searching)
            }
            if let problem { Text(problem).font(AOMFont.callout).foregroundStyle(AOMColor.warningText) }
            List(results) { city in
                Button {
                    weather.choose(city)
                    AOMToolWindows.shared.close("weather.city")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(city.label)
                        Text("\(city.timezone) · \(String(format: "%.2f, %.2f", city.latitude, city.longitude))")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Use \(city.label)")
            }
            .overlay { if searching { ProgressView() } else if results.isEmpty { Text(problem == nil ? "Search for your city" : "").foregroundStyle(AOMColor.textGuide) } }
            AOMFootnote("No location access: only the city name is sent", detail: "No location permission is used: only the name you type goes to Open-Meteo, and then the chosen city's coordinates.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
        }
        .padding(AOMSpace.x4)
        .onAppear { focused = true }
    }

    private func search() {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else { return }
        ticket += 1
        let mine = ticket
        searching = true
        problem = nil
        let provider = weather.provider
        Task { @MainActor in
            let found: Result<[WeatherCity], Error> = await { do { return .success(try await provider.search(name)) } catch { return .failure(error) } }()
            guard mine == ticket else { return }
            searching = false
            switch found {
            case .success(let cities):
                results = cities
                if cities.isEmpty { problem = "No city called “\(name)”" }
            case .failure(let error):
                results = []
                problem = (error as? WeatherError)?.message ?? error.localizedDescription
            }
        }
    }
}

/// 7.9: the weather card in the menu — a weather app's hierarchy in a menu's
/// width: city and condition, the temperature large with today's range,
/// six details (humidity, wind, UV, rain, sunrise, sunset), the next eight
/// hours and the week with range bars on one scale. Tight spacing, every row
/// earns its place; nothing is drawn for data the provider left out.
struct WeatherMenuCard: View {
    static let width: CGFloat = 360

    let city: WeatherCity?
    let reading: WeatherReading?
    let problem: WeatherError?

    private var timeZone: TimeZone { city.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let reading {
                hero(reading)
                details(reading)
                // From the hour it is now, not the one it was read in.
                let hours = AOMSkyNow.ahead(reading, in: city, at: Date())
                if hours.count > 1 { hourly(hours) }
                let (days, today) = AOMSkyNow.days(reading.days ?? [], in: city, at: Date())
                if days.count > 1 { weekly(days, today: today, now: reading) }
            } else {
                Text(city == nil ? "Choose a city below to see the weather." : "No reading yet — Refresh when you're online.")
                    .font(AOMFont.callout).foregroundStyle(.aomGuide)
                    .padding(.vertical, 6)
            }
            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(width: Self.width, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(city?.name ?? "Weather").font(AOMFont.section).lineLimit(1)
            if let admin = city?.country, !admin.isEmpty {
                Text(admin).font(AOMFont.caption).foregroundStyle(.aomGuide).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let reading {
                Text(reading.fetchedAt.formatted(date: .omitted, time: .shortened))
                    .font(AOMFont.caption.monospacedDigit()).foregroundStyle(.aomGuide)
                    .help("Updated")
            }
        }
    }

    private func hero(_ reading: WeatherReading) -> some View {
        HStack(alignment: .center, spacing: 12) {
            WeatherGlyph(code: reading.code, isDay: reading.isDay, size: 34)
                .frame(width: 44)
            Text("\(Int(reading.temperature.rounded()))°")
                .font(.system(size: AOMDisplaySize.number, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(MenuBarWeather.describe(code: reading.code)).font(AOMFont.body.weight(.semibold))
                HStack(spacing: 8) {
                    if let high = reading.high { Text("↑ \(Int(high.rounded()))°") }
                    if let low = reading.low { Text("↓ \(Int(low.rounded()))°") }
                    if let feels = reading.feelsLike { Text("Feels \(Int(feels.rounded()))°").foregroundStyle(.aomGuide) }
                }
                .font(AOMFont.caption.weight(.medium).monospacedDigit())
            }
            Spacer(minLength: 0)
        }
    }

    /// Gemini 7.9: four wider chips (2 × 2) and one line for the sun, so
    /// "104 km/h NNW" or "11 · Extreme" fit at a readable size; plain stacks,
    /// not a lazy grid, so the menu item measures its height right.
    private func details(_ reading: WeatherReading) -> some View {
        var chips: [(String, String, String)] = []
        if let humidity = reading.humidity { chips.append(("humidity.fill", "\(humidity)%", "Humidity")) }
        if let wind = reading.windSpeed {
            let unit = reading.unit == .fahrenheit ? "mph" : "km/h"
            let direction = reading.windDirection.map { " " + MenuBarWeather.compass($0) } ?? ""
            chips.append(("wind", "\(Int(wind.rounded())) \(unit)\(direction)", "Wind"))
        }
        if let uv = reading.uvIndex { chips.append(("sun.max.fill", "\(Int(uv.rounded())) · \(MenuBarWeather.uvBand(uv))", "UV index")) }
        if let rain = reading.rainChance { chips.append(("umbrella.fill", "\(rain)%", "Rain today")) }
        let rows = stride(from: 0, to: chips.count, by: 2).map { Array(chips[$0..<min($0 + 2, chips.count)]) }
        let sunrise = reading.sunrise.flatMap(clock), sunset = reading.sunset.flatMap(clock)
        return VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, chip in chipView(chip) }
                    if row.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
            if sunrise != nil || sunset != nil {
                HStack(spacing: 14) {
                    if let sunrise { Label { Text("Sunrise \(sunrise)") } icon: { Image(systemName: "sunrise.fill").symbolRenderingMode(.multicolor) } }
                    if let sunset { Label { Text("Sunset \(sunset)") } icon: { Image(systemName: "sunset.fill").symbolRenderingMode(.multicolor) } }
                    Spacer(minLength: 0)
                }
                .font(AOMFont.caption.weight(.medium).monospacedDigit())
                .padding(.horizontal, 2)
            }
            // 7.37: the next hours come with every reading; 7.36 drew them
            // nowhere (only a test read `trend`).
            if let trend = MenuBarWeather.trend(reading) {
                Label(trend, systemImage: "clock.arrow.circlepath")
                    .aomText(AOMFont.caption.weight(.medium).monospacedDigit(), .aomGuide)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }
        }
    }

    private func chipView(_ chip: (String, String, String)) -> some View {
        HStack(spacing: 7) {
            Image(systemName: chip.0).symbolRenderingMode(.multicolor).font(AOMFont.body).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(chip.1).font(AOMFont.callout.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.85)
                Text(chip.2).font(AOMFont.caption).foregroundStyle(.aomGuide).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .weatherWell(radius: AOMRadius.control)
        .accessibilityElement(children: .combine)
    }

    private func hourly(_ hours: [WeatherHour]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(hours.prefix(8).enumerated()), id: \.offset) { index, hour in
                VStack(spacing: 3) {
                    // Now is the reading itself, so it matches the big number (Gemini 7.9).
                    let (isNow, isRead) = reading.flatMap { index == 0 ? AOMSkyNow.isNow(hour, $0, in: city, at: Date()) : nil } ?? (false, false)
                    let now = isRead ? reading : nil
                    Text(isNow ? "Now" : hourLabel(hour.time)).font(AOMFont.badge.weight(isNow ? .semibold : .regular))
                        .foregroundStyle(.aomInk(quiet: !isNow)).lineLimit(1).minimumScaleFactor(0.8)
                    WeatherGlyph(code: now?.code ?? hour.code, isDay: now?.isDay ?? hour.isDay, size: 13).frame(height: 16)
                    Text("\(Int((now?.temperature ?? hour.temperature).rounded()))°").font(AOMFont.caption.weight(.semibold).monospacedDigit())
                    Text(hour.rain.map { $0 >= 20 ? "\($0)%" : " " } ?? " ")
                        .font(AOMFont.badge.monospacedDigit()).foregroundStyle(AOMColor.blueText)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 6)
        .weatherWell(radius: AOMRadius.control)
    }

    private func weekly(_ days: [WeatherDay], today: String, now: WeatherReading) -> some View {
        let lowest = days.map(\.low).min() ?? 0, highest = days.map(\.high).max() ?? 1
        return VStack(spacing: 2) {
            ForEach(Array(days.prefix(7).enumerated()), id: \.offset) { _, day in
                let isToday = day.date == today
                HStack(spacing: 6) {
                    Text(isToday ? "Today" : dayLabel(day.date)).font(AOMFont.caption.weight(isToday ? .semibold : .regular))
                        .frame(width: 46, alignment: .leading).lineLimit(1)
                    WeatherGlyph(code: day.code, isDay: true, size: 12).frame(width: 20)
                    Text(day.rain.map { $0 >= 20 ? "\($0)%" : "" } ?? "")
                        .font(AOMFont.badge.monospacedDigit()).foregroundStyle(AOMColor.blueText)
                        .frame(width: 36, alignment: .leading)
                    Text("\(Int(day.low.rounded()))°").font(AOMFont.caption.monospacedDigit()).foregroundStyle(.aomGuide)
                        .frame(width: 30, alignment: .trailing)
                    WeatherRangeBar(low: day.low, high: day.high, lowest: lowest, highest: highest,
                                    current: isToday ? now.temperature : nil, fahrenheit: now.unit == .fahrenheit)
                        .frame(height: 5)
                    Text("\(Int(day.high.rounded()))°").font(AOMFont.caption.weight(.medium).monospacedDigit())
                        .frame(width: 30, alignment: .trailing)
                }
                .frame(height: 20)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .weatherWell(radius: AOMRadius.control)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let problem {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(AOMColor.warningText).lineLimit(1)
                    .help(problem.message)
            } else if let reading, Date().timeIntervalSince(reading.fetchedAt) > MenuBarWeather.maxAge {
                Text("Last saved reading").foregroundStyle(.aomGuide)
            }
            Spacer(minLength: 4)
            Text("Open-Meteo · CC BY 4.0").foregroundStyle(.aomGuide)
        }
        .font(AOMFont.caption)
    }

    // MARK: Times in the city's own zone

    private func parse(_ text: String, format: String) -> Date? {
        return AOMFormatters.date(format, timeZone: timeZone).date(from: text)
    }

    private func clock(_ text: String) -> String? {
        guard let date = parse(text, format: "yyyy-MM-dd'T'HH:mm") else { return nil }
        return AOMFormatters.template("jmm", timeZone: timeZone).string(from: date)
    }

    private func hourLabel(_ text: String) -> String {
        guard let date = parse(text, format: "yyyy-MM-dd'T'HH:mm") else { return String(text.suffix(5).prefix(2)) }
        return AOMFormatters.template("j", timeZone: timeZone).string(from: date)
    }

    private func dayLabel(_ text: String) -> String {
        guard let date = parse(text, format: "yyyy-MM-dd") else { return text }
        return AOMFormatters.template("EEE", timeZone: timeZone).string(from: date)
    }
}

/// A day's range on the week's scale, cool to warm, with now as a dot.
struct WeatherRangeBar: View {
    let low: Double
    let high: Double
    let lowest: Double
    let highest: Double
    var current: Double?
    var fahrenheit = false

    var body: some View {
        GeometryReader { geometry in
            let span = max(1, highest - lowest)
            let start = CGFloat((low - lowest) / span) * geometry.size.width
            let end = CGFloat((high - lowest) / span) * geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [Self.color(celsius(low)), Self.color(celsius(high))], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(5, end - start))
                    .offset(x: start)
                if let current {
                    Circle().fill(Color.white).overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 0.75))
                        .frame(width: 6, height: 6)
                        .offset(x: min(max(0, CGFloat((current - lowest) / span) * geometry.size.width - 3), geometry.size.width - 6))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func celsius(_ value: Double) -> Double { fahrenheit ? (value - 32) * 5 / 9 : value }

    /// Blue below freezing through green and yellow to orange-red in heat (°C scale).
    static func color(_ celsius: Double) -> Color {
        switch celsius {
        case ..<0: return Color(red: 0.36, green: 0.62, blue: 0.98)
        case ..<10: return Color(red: 0.33, green: 0.80, blue: 0.85)
        case ..<18: return Color(red: 0.45, green: 0.82, blue: 0.45)
        case ..<25: return Color(red: 0.98, green: 0.80, blue: 0.25)
        default: return Color(red: 0.98, green: 0.47, blue: 0.22)
        }
    }
}

struct WeatherWell: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    /// A quiet fill, with a hairline in light mode where the fill alone
    /// disappears on white (Gemini 7.9).
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.primary.opacity(scheme == .dark ? 0.07 : 0.045), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.06 : 0.09), lineWidth: 0.5))
    }
}

/// A weather symbol that reads in both modes: Apple's multicolour symbols in
/// dark mode; in light mode their white clouds vanish on white, so each kind
/// of weather gets its own tint (sun orange, cloud grey, rain blue …).
struct WeatherGlyph: View {
    let code: Int
    let isDay: Bool
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let symbol = Image(systemName: MenuBarWeather.colorSymbol(code: code, isDay: isDay)).font(.system(size: size))
        if scheme == .dark {
            symbol.symbolRenderingMode(.multicolor)
        } else {
            symbol.symbolRenderingMode(.hierarchical).foregroundStyle(Self.ink(code: code, isDay: isDay).color)
        }
    }

    static func ink(code: Int, isDay: Bool) -> AOMInk {
        switch code {
        case 0, 1: return isDay ? AOMWeatherInk.sun : AOMWeatherInk.moon
        case 2: return isDay ? AOMWeatherInk.sunAndCloud : AOMWeatherInk.moon
        case 51...67, 80...82: return AOMWeatherInk.rain
        case 71...77, 85, 86: return AOMWeatherInk.snow
        case 95...99: return AOMWeatherInk.storm
        default: return AOMWeatherInk.cloud
        }
    }
}
