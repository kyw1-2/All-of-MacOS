import AOMCore
import AppKit
import Combine
import SwiftUI

@MainActor
final class MenuBarWeather: NSObject, ObservableObject, NSMenuDelegate {
    static let shared = MenuBarWeather()

    enum Display: String, CaseIterable, Codable { case temperature, feelsLike, iconOnly }

    /// 7.11: what sits beside the icon, in the person's order (Menu Bar ›
    /// Weather). An empty list is the icon alone.
    enum Field: String, CaseIterable, Codable, Identifiable {
        case temperature, feelsLike, highLow, rainChance, humidity, wind
        var title: String {
            switch self {
            case .temperature: return "Temperature · 기온"
            case .feelsLike: return "Feels like · 체감"
            case .highLow: return "Today's high and low · 최고/최저"
            case .rainChance: return "Chance of rain today · 강수확률"
            case .humidity: return "Humidity · 습도"
            case .wind: return "Wind speed · 풍속"
            }
        }
    }

    static let fieldsKey = "AOMWeather.fields.v1"

    /// Pure: the fields an older setting means (Temp, Feels or Icon only).
    nonisolated static func fields(migrating display: Display) -> [Field] {
        switch display {
        case .temperature: return [.temperature]
        case .feelsLike: return [.feelsLike]
        case .iconOnly: return []
        }
    }
    enum Unit: String, CaseIterable, Codable { case celsius, fahrenheit }

    static let cityKey = "AOMWeather.city.v1"
    static let readingKey = "AOMWeather.reading.v1"
    static let displayKey = "AOMWeather.display"
    static let unitKey = "AOMWeather.unit"
    static let maxAge: TimeInterval = 30 * 60
    /// Now and the next twelve hours, in the menu's card.
    nonisolated static let hoursAhead = 13
    static let recentKey = "AOMWeather.recent.v1"
    static let todayKey = "AOMWeatherInToday"
    /// 9.3.1: the city was asked for since the weather was turned on. Closing
    /// that window without one had it come up with every start of AOM; the
    /// icon's menu, Today and Settings all still have Choose City.
    static let askedKey = "AOMWeather.askedCity"

    /// The last three cities chosen, newest first (Gemini 7.6 idea).
    @Published private(set) var recent: [WeatherCity] = []

    @Published private(set) var city: WeatherCity?
    @Published private(set) var reading: WeatherReading?
    @Published private(set) var problem: WeatherError?
    @Published var display: Display { didSet { UserDefaults.standard.set(display.rawValue, forKey: Self.displayKey); updateItem() } }
    /// 7.11: the menu bar's fields, in order; saved at once, restored at launch.
    @Published var fields: [Field] {
        didSet {
            UserDefaults.standard.set(fields.map(\.rawValue), forKey: Self.fieldsKey)
            updateItem()
        }
    }

    /// The reading for the chosen city in the chosen unit (converted from the
    /// cached one until a new one arrives), or nil.
    var current: WeatherReading? {
        guard let reading, let city, reading.cityID == city.id else { return nil }
        return reading.converted(to: unit)
    }
    @Published var unit: Unit {
        didSet {
            UserDefaults.standard.set(unit.rawValue, forKey: Self.unitKey)
            if oldValue != unit { updateItem(); refresh(force: true) }
        }
    }

    /// 9.2 (re-review 05-21): Today and the panel ask for the weather by
    /// themselves, also while it isn't in the menu bar, so they have a switch
    /// of their own.
    @Published var showsInToday: Bool {
        didSet {
            guard oldValue != showsInToday else { return }
            UserDefaults.standard.set(showsInToday, forKey: Self.todayKey)
            if showsInToday { refreshForToday() }
        }
    }

    /// What Today and the panel show.
    var forToday: WeatherReading? { showsInToday ? current : nil }

    var provider = WeatherProvider.openMeteo
    private var item: NSStatusItem?
    private let presenter = StatusMenuPresenter()
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    private var screenInUse = true
    private var inFlight: Task<Void, Never>?
    /// Bumped when the city or unit changes: an older reply is dropped.
    private var generation = 0
    private var waitUntil: Date?
    private var triedAt: Date?

    override init() {
        let defaults = UserDefaults.standard
        city = defaults.data(forKey: Self.cityKey).flatMap { try? JSONDecoder().decode(WeatherCity.self, from: $0) }
        reading = defaults.data(forKey: Self.readingKey).flatMap { try? JSONDecoder().decode(WeatherReading.self, from: $0) }
        let oldDisplay = Display(rawValue: defaults.string(forKey: Self.displayKey) ?? "") ?? .temperature
        display = oldDisplay
        // An upgrade keeps what the menu bar showed (an icon-only bar stays icon only).
        if let saved = defaults.stringArray(forKey: Self.fieldsKey) {
            fields = saved.compactMap(Field.init(rawValue:))
        } else {
            fields = Self.fields(migrating: oldDisplay)
        }
        unit = Unit(rawValue: defaults.string(forKey: Self.unitKey) ?? "") ?? (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        showsInToday = defaults.object(forKey: Self.todayKey) as? Bool ?? true
        recent = defaults.data(forKey: Self.recentKey).flatMap { try? JSONDecoder().decode([WeatherCity].self, from: $0) } ?? []
        super.init()
    }

    // MARK: Lifecycle

    /// 7.24 (Stats' combined modules): the weather inside AOM's own icon
    /// instead of an icon of its own — one fewer item beside the notch.
    static let combinedKey = "AOMWeatherInAOMIcon"
    @StoredFlag(combinedKey) static var showsInAOMIcon: Bool
    /// The short line AOM's icon shows when combined ("12°"), nil otherwise.
    @Published private(set) var combinedText: String?
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        if !Self.showsInAOMIcon, item == nil {
            // One item, however often the module is turned off and on.
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "AOMMenuBarWeather"
            if #available(macOS 27, *), let button = item.button {
                // A permanent item.menu bypasses the button action. Own the
                // press on this separate icon so a second one only dismisses.
                button.target = self
                button.action = #selector(weatherPressed(_:))
                button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            } else {
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
            }
            self.item = item
        }
        updateItem()
        if city == nil, !UserDefaults.standard.bool(forKey: Self.askedKey) {
            UserDefaults.standard.set(true, forKey: Self.askedKey)
            DispatchQueue.main.async { Self.openCityPicker() }
        }
        // Told the present state at once, so this asks for the first reading too.
        screenUse = AOMScreenUse.shared.$isInUse.removeDuplicates().sink { [weak self] inUse in
            self?.screenInUse = inUse
            if inUse { self?.refresh() } else { self?.schedule() }
        }
    }

    /// Asks again when it is time, and only while someone is at the screen
    /// (9.2, re-review 05-20: a timer woke every five minutes to find, five
    /// times out of six, that the reading was still good).
    private func schedule(now: Date = Date()) {
        timer?.invalidate()
        timer = nil
        guard running, screenInUse, city != nil else { return }
        let timer = Timer(fire: Self.nextRefresh(reading, city: city, unit: unit, waitUntil: waitUntil, now: now), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Moves the weather into AOM's icon or back to its own.
    func setShowsInAOMIcon(_ on: Bool) {
        guard on != Self.showsInAOMIcon else { return }
        AOMStatusPanelController.shared.close()
        Self.showsInAOMIcon = on
        guard running else { return }
        stop()
        start()
    }

    func stop() {
        running = false
        if city == nil { UserDefaults.standard.removeObject(forKey: Self.askedKey) }
        combinedText = nil
        NotificationCenter.default.post(name: AOMCombinedStatus.didChange, object: nil)
        timer?.invalidate()
        timer = nil
        screenUse = nil
        inFlight?.cancel()
        inFlight = nil
        generation += 1
        presenter.cancel()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    func choose(_ city: WeatherCity) {
        self.city = city
        if let data = try? JSONEncoder().encode(city) { UserDefaults.standard.set(data, forKey: Self.cityKey) }
        recent = Self.remember(city, in: recent)
        if let data = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(data, forKey: Self.recentKey) }
        reading = nil
        triedAt = nil
        // The last city's failure isn't this one's; a wait asked for still holds.
        if waitUntil.map({ $0 <= Date() }) ?? true { problem = nil }
        UserDefaults.standard.removeObject(forKey: Self.readingKey)
        // The item shows the new city at once, even while a 429 wait holds the request.
        updateItem()
        refresh(force: true)
    }

    /// Pure: `city` first, then up to two others, each once.
    nonisolated static func remember(_ city: WeatherCity, in recent: [WeatherCity]) -> [WeatherCity] {
        Array(([city] + recent.filter { $0.id != city.id }).prefix(3))
    }

    /// "Next 6 h: 3° → -1° · rain up to 40%".
    nonisolated static func trend(_ reading: WeatherReading) -> String? {
        guard let hours = reading.nextHours, let first = hours.first, let last = hours.last, hours.count >= 2 else { return nil }
        var text = "Next \(hours.count) h: \(Int(first.rounded()))° → \(Int(last.rounded()))°"
        if let rain = reading.nextRain?.max(), rain > 0 { text += " · rain up to \(rain)%" }
        return text
    }

    // MARK: Refresh

    /// Pure: a reading is used for 30 minutes, for its own city and unit.
    nonisolated static func isFresh(_ reading: WeatherReading?, city: WeatherCity?, unit: Unit, now: Date) -> Bool {
        guard let reading, let city, reading.cityID == city.id, reading.unit == unit else { return false }
        return now.timeIntervalSince(reading.fetchedAt) < maxAge
    }

    /// Pure: when to ask again. As the reading gets old, or five minutes after
    /// a try that brought none; never before the provider's own time.
    nonisolated static func nextRefresh(_ reading: WeatherReading?, city: WeatherCity?, unit: Unit, waitUntil: Date?, now: Date) -> Date {
        let old = isFresh(reading, city: city, unit: unit, now: now) ? reading?.fetchedAt.addingTimeInterval(maxAge) : nil
        return max(old ?? now.addingTimeInterval(300), waitUntil ?? .distantPast)
    }

    func refresh(force: Bool = false) {
        defer { schedule() }
        guard let city else { updateItem(); return }
        // 9.3.1: with the weather out of the menu bar, Today and the panel,
        // nothing is asked, as its switch promises; choosing a city or a unit did.
        guard running || showsInToday else { return }
        let now = Date()
        if let waitUntil, now < waitUntil { return }
        if !force, Self.isFresh(reading, city: city, unit: unit, now: now) { return }
        if force { inFlight?.cancel(); inFlight = nil; generation += 1 }
        guard inFlight == nil else { return }       // one request at a time
        let generation = generation, unit = unit, provider = provider
        inFlight = Task { [weak self] in
            let result: Result<WeatherReading, WeatherError>
            do { result = .success(try await provider.fetch(city, unit)) }
            catch let error as WeatherError { result = .failure(error) }
            catch is CancellationError {
                // Gemini 7.9: a cancel AOM didn't ask for (the network layer)
                // must still free the slot, or refreshing stops for good.
                if let self, generation == self.generation { self.inFlight = nil }
                return
            }
            catch { result = .failure(.failed(error.localizedDescription)) }
            // Only the current request clears the slot (Gemini 7.6: an old one
            // used to clear the new one's, so two could run at once).
            guard let self, generation == self.generation else { return }
            self.inFlight = nil
            defer { self.schedule() }
            guard self.city?.id == city.id else { return }
            switch result {
            case .success(let reading):
                self.reading = reading
                self.problem = nil
                if let data = try? JSONEncoder().encode(reading) { UserDefaults.standard.set(data, forKey: Self.readingKey) }
            case .failure(let error):
                self.problem = error
                if case .limited(let until) = error { self.waitUntil = until }
            }
            self.updateItem()
        }
    }

    /// 9.0: Today keeps the reading fresh while it is on screen, with the menu
    /// bar module on or off: at most one try in five minutes, and one at once
    /// for a reading saved before it had the whole day. Nothing is asked
    /// before a city is chosen, or while Today is to show no weather.
    func refreshForToday(now: Date = Date()) {
        guard showsInToday, city != nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        if let triedAt, now.timeIntervalSince(triedAt) < 300 { return }
        let whole = reading?.timeline != nil
        if whole, Self.isFresh(reading, city: city, unit: unit, now: now) { return }
        triedAt = now
        refresh(force: !whole)
    }

    /// The hours of `day` on this Mac's clock, read from the forecast once for
    /// a reading and a day (9.2, re-review 05-24: sixty times written out as
    /// words were read again at every redraw).
    func hours(on day: Date) -> [Int: WeatherHour] {
        guard let current else { return [:] }
        let key = HoursKey(fetchedAt: current.fetchedAt, city: current.cityID, unit: current.unit, day: Calendar.current.startOfDay(for: day))
        if let known = knownHours, known.key == key { return known.hours }
        let zone = city.flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        let hours = WeatherTimeline.hours(current.timeline ?? [], zone: zone, day: day)
        knownHours = (key, hours)
        return hours
    }

    private struct HoursKey: Equatable {
        let fetchedAt: Date
        let city: Int
        let unit: Unit
        let day: Date
    }
    private var knownHours: (key: HoursKey, hours: [Int: WeatherHour])?

    // MARK: Pure parts

    /// Seconds or an HTTP date; at least a minute, at most a day.
    nonisolated static func retryAfter(_ header: String?, now: Date) -> Date {
        if let header, let seconds = Double(header.trimmingCharacters(in: .whitespaces)) {
            return now.addingTimeInterval(min(86_400, max(60, seconds)))
        }
        if let header {
            // 7.27: cached formatters throughout (a menu opening made ~28).
            if let date = AOMFormatters.rfc1123.date(from: header) { return min(now.addingTimeInterval(86_400), max(now.addingTimeInterval(60), date)) }
        }
        return now.addingTimeInterval(600)
    }

    nonisolated static func parseCities(_ data: Data) throws -> [WeatherCity] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw WeatherError.failed("Unreadable answer") }
        let results = object["results"] as? [[String: Any]] ?? []
        return results.compactMap { row in
            guard let id = row["id"] as? Int, let name = row["name"] as? String,
                  let latitude = row["latitude"] as? Double, let longitude = row["longitude"] as? Double else { return nil }
            return WeatherCity(id: id, name: name, admin: row["admin1"] as? String, country: row["country"] as? String,
                               timezone: row["timezone"] as? String ?? "auto", latitude: latitude, longitude: longitude)
        }
    }

    nonisolated static func parseForecast(_ data: Data, city: WeatherCity, unit: Unit, now: Date) throws -> WeatherReading {
        // Provider numbers are later rounded to Int, including after unit
        // conversion. Treat out-of-scale values like missing measurements.
        func measurement(_ raw: Any?) -> Double? {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  abs(number.doubleValue) <= 1_000_000 else { return nil }
            return number.doubleValue
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = object["current"] as? [String: Any],
              let temperature = measurement(current["temperature_2m"]) else { throw WeatherError.failed("The forecast had no temperature") }
        let daily = object["daily"] as? [String: Any]
        func first(_ key: String) -> Double? { measurement((daily?[key] as? [Any])?.first) }
        let hourly = object["hourly"] as? [String: Any]
        // 9.0: the answer starts yesterday; what comes next starts at the hour
        // the reading was taken in ("2026-12-22T14:15" → "2026-12-22T14").
        func strings(_ source: [String: Any]?, _ key: String) -> [String?] { (source?[key] as? [Any])?.map { $0 as? String } ?? [] }
        let times = strings(hourly, "time")
        let firstHour = String((current["time"] as? String ?? "").prefix(13))
        let from = firstHour.isEmpty ? 0 : (times.firstIndex { ($0 ?? "") >= firstHour } ?? times.count)
        func upcoming(_ key: String) -> [Double]? {
            (hourly?[key] as? [Any]).map { $0.dropFirst(from).prefix(Self.hoursAhead).compactMap { measurement($0) } }
        }
        let hours = upcoming("temperature_2m")
        let rain = upcoming("precipitation_probability")?.map { Int($0) }
        var reading = WeatherReading(cityID: city.id, temperature: temperature,
                              feelsLike: measurement(current["apparent_temperature"]),
                              code: (current["weather_code"] as? NSNumber)?.intValue ?? 0,
                              isDay: ((current["is_day"] as? NSNumber)?.intValue ?? 1) == 1,
                              low: first("temperature_2m_min"), high: first("temperature_2m_max"),
                              rainChance: first("precipitation_probability_max").map { Int($0.rounded()) },
                              fetchedAt: now, unit: unit, nextHours: hours?.isEmpty == false ? hours : nil, nextRain: rain?.isEmpty == false ? rain : nil)
        // 7.9: the rest of the card. Every part is optional; a missing one
        // just isn't drawn.
        func number(_ key: String) -> Double? { measurement(current[key]) }
        reading.humidity = number("relative_humidity_2m").map { Int($0.rounded()) }
        reading.windSpeed = number("wind_speed_10m")
        reading.windDirection = number("wind_direction_10m").map { Int($0.rounded()) }
        reading.uvIndex = number("uv_index")
        func numbers(_ source: [String: Any]?, _ key: String) -> [Double?] { (source?[key] as? [Any])?.map { measurement($0) } ?? [] }
        reading.sunrise = strings(daily, "sunrise").first ?? nil
        reading.sunset = strings(daily, "sunset").first ?? nil
        let temps = numbers(hourly, "temperature_2m")
        let rains = numbers(hourly, "precipitation_probability"), codes = numbers(hourly, "weather_code"), days = numbers(hourly, "is_day")
        let hourRows: [WeatherHour] = times.indices.compactMap { index in
            guard let time = times[index], temps.indices.contains(index), let temp = temps[index] else { return nil }
            return WeatherHour(time: time, temperature: temp,
                               rain: rains.indices.contains(index) ? rains[index].map { Int($0.rounded()) } : nil,
                               // -1: not told, which isn't a clear sky (9.6.2).
                               code: codes.indices.contains(index) ? Int(codes[index] ?? -1) : -1,
                               isDay: days.indices.contains(index) ? (days[index] ?? 1) == 1 : true)
        }
        // By its time: a row without a temperature isn't in the list, and the
        // forecast began an hour late for each.
        let ahead = Array(hourRows.drop { $0.time < firstHour }.prefix(Self.hoursAhead))
        reading.hours = ahead.isEmpty ? nil : ahead
        reading.timeline = hourRows.isEmpty ? nil : hourRows
        let dates = strings(daily, "time"), highs = numbers(daily, "temperature_2m_max"), lows = numbers(daily, "temperature_2m_min")
        let dayCodes = numbers(daily, "weather_code"), dayRain = numbers(daily, "precipitation_probability_max")
        let dayRows: [WeatherDay] = dates.indices.compactMap { index in
            guard let date = dates[index], highs.indices.contains(index), lows.indices.contains(index), let high = highs[index], let low = lows[index] else { return nil }
            return WeatherDay(date: date, code: dayCodes.indices.contains(index) ? Int(dayCodes[index] ?? -1) : -1,
                              high: high, low: low, rain: dayRain.indices.contains(index) ? dayRain[index].map { Int($0.rounded()) } : nil)
        }
        reading.days = dayRows.isEmpty ? nil : dayRows
        return reading
    }

    /// Pure (7.9): N, NE … NW for a wind direction in degrees.
    nonisolated static func compass(_ degrees: Int) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let normalized = ((degrees % 360) + 360) % 360
        return points[Int((Double(normalized) / 45).rounded()) % 8]
    }

    /// Pure (7.9): the UV index's band (WHO).
    nonisolated static func uvBand(_ index: Double) -> String {
        switch index {
        case ..<3: return "Low"
        case ..<6: return "Moderate"
        case ..<8: return "High"
        case ..<11: return "Very high"
        default: return "Extreme"
        }
    }

    /// Filled, coloured symbols for the card (the menu bar keeps the outline ones).
    nonisolated static func colorSymbol(code: Int, isDay: Bool) -> String {
        let name = symbol(code: code, isDay: isDay)
        return name == "thermometer.medium" ? name : name + ".fill"
    }

    /// 7.11: the text beside the icon — "20°C · 습도 64% · 강수 30%" — and the
    /// whole of it for the tooltip. Missing values are left out; a long
    /// combination drops its last fields first to stay within `limit`.
    nonisolated static func line(_ reading: WeatherReading?, fields: [Field], limit: Int = 30) -> (text: String, full: String) {
        guard !fields.isEmpty else { return ("", "") }
        guard let reading else { return ("—", "") }
        let suffix = reading.unit == .fahrenheit ? "°F" : "°C"
        func degrees(_ value: Double) -> String { "\(Int(value.rounded()))\(suffix)" }
        let parts: [String] = fields.compactMap { field in
            switch field {
            case .temperature: return degrees(reading.temperature)
            case .feelsLike: return reading.feelsLike.map { "체감 " + degrees($0) }
            case .highLow:
                guard let high = reading.high, let low = reading.low else { return nil }
                return "↑\(degrees(high)) ↓\(degrees(low))"
            case .rainChance: return reading.rainChance.map { "강수 \($0)%" }
            case .humidity: return reading.humidity.map { "습도 \($0)%" }
            case .wind:
                return reading.windSpeed.map { "바람 \(Int($0.rounded()))" + (reading.unit == .fahrenheit ? "mph" : "km/h") }
            }
        }
        guard !parts.isEmpty else { return ("—", "") }
        let full = parts.joined(separator: " · ")
        var shown = parts
        while shown.count > 1, shown.joined(separator: " · ").count > limit { shown.removeLast() }
        return (shown.joined(separator: " · "), full)
    }

    /// WMO weather codes as SF Symbols.
    nonisolated static func symbol(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max" : "moon.stars"
        case 1, 2: return isDay ? "cloud.sun" : "cloud.moon"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51...57: return "cloud.drizzle"
        case 61...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return "thermometer.medium"
        }
    }

    nonisolated static func describe(code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "Weather"
        }
    }

    /// What VoiceOver reads for the item.
    nonisolated static func spoken(city: WeatherCity?, reading: WeatherReading?, problem: WeatherError?) -> String {
        guard let city else { return "Weather: choose a city" }
        guard let reading, reading.cityID == city.id else {
            return "Weather in \(city.name): no reading yet" + (problem.map { ", \($0.message)" } ?? "")
        }
        var text = "Weather in \(city.name): \(describe(code: reading.code)), \(Int(reading.temperature.rounded())) degrees"
        if let feels = reading.feelsLike { text += ", feels like \(Int(feels.rounded()))" }
        return text + ". Updated \(AOMDayRibbon.clock(of: reading.fetchedAt))"
    }

    // MARK: Item and menu

    private func updateItem() {
        // 9.0: Today reads the weather too; with the module off nothing of it
        // belongs in the menu bar.
        guard running else { return }
        if Self.showsInAOMIcon {
            let text = city == nil ? nil : Self.line(current, fields: fields).text
            let next = text.map { AOMStatusItemWidth.stable($0, key: "weather") }
            if combinedText != next {
                combinedText = next
                NotificationCenter.default.post(name: AOMCombinedStatus.didChange, object: nil)
            }
            return
        }
        guard let button = item?.button else { return }
        let current = self.current
        let image = NSImage(systemSymbolName: current.map { Self.symbol(code: $0.code, isDay: $0.isDay) } ?? "cloud.sun",
                            accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold)) ?? image
        button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let line = Self.line(current, fields: fields)
        button.imagePosition = fields.isEmpty ? .imageOnly : .imageLeading
        button.title = city == nil ? "" : AOMStatusItemWidth.stable(line.text, key: "weather")
        // A disabled NSStatusBarButton renders all weather content washed out.
        // Keep contrast even offline; stale data is called out by its timestamp
        // and the accessibility description, never by making the item illegible.
        button.appearsDisabled = false
        let spoken = Self.spoken(city: city, reading: current, problem: problem)
        button.setAccessibilityLabel(spoken)
        // The whole line (when shortened) and when it was measured, also offline.
        button.toolTip = line.full.isEmpty || line.full == line.text ? spoken : "\(line.full)\n\(spoken)"
    }

    @objc private func weatherPressed(_ sender: NSStatusBarButton) {
        guard sender === item?.button else { return }
        // Keep the native forecast card, submenu, key equivalents and menu navigation.
        presenter.toggle(from: sender) {
            let menu = NSMenu()
            menuNeedsUpdate(menu)
            return menu
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // 9.3.1: or AppKit turns Refresh Now back on with no city to refresh.
        menu.autoenablesItems = false
        let card = NSMenuItem(title: "Weather details", action: nil, keyEquivalent: "")
        let summary = NSHostingView(rootView: WeatherMenuCard(city: city, reading: current, problem: problem))
        summary.frame = NSRect(x: 0, y: 0, width: WeatherMenuCard.width, height: 10)
        summary.frame.size.height = summary.fittingSize.height
        card.view = summary
        card.isEnabled = false
        menu.addItem(card)
        menu.addItem(.separator())
        // 7.11: the menu bar's own fields, then the full editor in Settings.
        let display = NSMenuItem(title: "Menu Bar Display…", action: #selector(openDisplaySettings), keyEquivalent: ",")
        display.target = self
        menu.addItem(display)
        let show = NSMenuItem(title: "Show", action: nil, keyEquivalent: "")
        let showMenu = NSMenu()
        for field in Field.allCases {
            let entry = NSMenuItem(title: field.title, action: #selector(toggleField(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = field.rawValue
            entry.state = fields.contains(field) ? .on : .off
            showMenu.addItem(entry)
        }
        showMenu.addItem(.separator())
        for (choice, title) in [(Unit.celsius, "Celsius (°C)"), (.fahrenheit, "Fahrenheit (°F)")] {
            let entry = NSMenuItem(title: title, action: #selector(pickUnit(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = choice.rawValue
            entry.state = unit == choice ? .on : .off
            showMenu.addItem(entry)
        }
        show.submenu = showMenu
        menu.addItem(show)
        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        refresh.isEnabled = city != nil
        menu.addItem(refresh)
        let choose = NSMenuItem(title: city == nil ? "Choose City…" : "Change City…", action: #selector(chooseCity), keyEquivalent: "")
        choose.target = self
        menu.addItem(choose)
        for other in recent where other.id != city?.id {
            let entry = NSMenuItem(title: "Switch to \(other.name)", action: #selector(pickRecent(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = other.id
            entry.toolTip = other.label
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let manage = NSMenuItem(title: "Manage Menu Bar…", action: #selector(openManagement), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        let off = NSMenuItem(title: "Turn Off Weather", action: #selector(turnOff), keyEquivalent: "")
        off.target = self
        menu.addItem(off)
    }

    /// `--aom-preview-menubar-sample`: a full reading for Seoul, no network.
    /// A winter's day in Seoul on this Mac's clock: "now" is the hour it is,
    /// so the sky, the day's bar, the panel and the menu bar all agree.
    func loadSample(now: Date = Date()) {
        let seoul = WeatherCity(id: 1835848, name: "서울특별시", admin: "Seoul", country: "South Korea", timezone: "Asia/Seoul",
                                latitude: 37.566, longitude: 126.978)
        city = seoul
        problem = nil
        let warmth: [Double] = [-4, -4, -5, -5, -6, -6, -6, -6, -5, -3, -1, 1, 3, 4, 5, 5, 4, 2, 1, 0, -1, -2, -3, -4]
        let start = Calendar.current.startOfDay(for: now), hour = Calendar.current.component(.hour, from: now)
        let stamp = AOMFormatters.date("yyyy-MM-dd'T'HH:mm", timeZone: TimeZone(identifier: seoul.timezone) ?? .current)
        // Today and half of tomorrow.
        let timeline = (0..<37).map { index in
            let clock = index % 24
            return WeatherHour(time: stamp.string(from: start.addingTimeInterval(Double(index) * 3600)), temperature: warmth[clock],
                               rain: (14...16).contains(clock) ? 60 : 0,
                               code: (14...16).contains(clock) ? 61 : [12, 13, 18, 19].contains(clock) ? 2 : clock == 17 ? 3 : 0,
                               isDay: (8..<18).contains(clock))
        }
        let ahead = Array(timeline[hour..<(hour + 13)]), current = timeline[hour]
        let day = { (offset: Int) in String(stamp.string(from: start.addingTimeInterval(Double(offset) * 86_400 + 43_200)).prefix(10)) }
        let week: [(code: Int, high: Double, low: Double, rain: Int)] = [
            (61, 5, -6, 60), (61, 7.4, 0.8, 70), (3, 5, -2.5, 20), (71, 1.2, -6.1, 60), (1, 3.3, -4.8, 0), (2, 6, -1, 10), (0, 8.2, 0.4, 0)]
        var sample = WeatherReading(cityID: seoul.id, temperature: current.temperature, feelsLike: current.temperature - 3, code: current.code,
                                    isDay: current.isDay, low: warmth.min(), high: warmth.max(), rainChance: 60, fetchedAt: now, unit: .celsius,
                                    nextHours: ahead.map(\.temperature), nextRain: ahead.compactMap(\.rain))
        sample.humidity = 56
        sample.windSpeed = 4.3
        sample.windDirection = 246
        sample.uvIndex = 3.1
        sample.sunrise = day(0) + "T07:43"
        sample.sunset = day(0) + "T17:17"
        sample.hours = ahead
        sample.days = week.enumerated().map { WeatherDay(date: day($0.offset), code: $0.element.code, high: $0.element.high, low: $0.element.low, rain: $0.element.rain) }
        sample.timeline = timeline
        reading = sample
    }

    @objc private func pickUnit(_ sender: NSMenuItem) { unit = Unit(rawValue: sender.representedObject as? String ?? "") ?? unit }
    @objc private func toggleField(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let field = Field(rawValue: raw) else { return }
        if let index = fields.firstIndex(of: field) { fields.remove(at: index) } else { fields.append(field) }
    }

    @objc private func openDisplaySettings() { MenuBarNavigation.open(tab: .weather) }

    @objc private func refreshNow() { waitUntil = waitUntil.flatMap { $0 > Date() ? $0 : nil }; refresh(force: true) }
    @objc private func chooseCity() { Self.openCityPicker() }
    @objc private func openManagement() { MenuBarNavigation.open() }
    @objc private func pickRecent(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? Int, let other = recent.first(where: { $0.id == id }) { choose(other) }
    }
    @objc private func turnOff() { AOMModuleSwitches.shared.set(.weather, on: false) }

    static func openCityPicker() {
        AOMToolWindows.shared.show("weather.city", title: "Weather City", size: NSSize(width: 460, height: 420),
                                   minSize: NSSize(width: 380, height: 300), autosave: "AOMWeatherCityWindow") {
            WeatherCityPicker(weather: .shared)
        }
    }
}

/// 9832da1c, shared in 7.61: on macOS 27 a permanent `item.menu` on an icon of
/// its own doesn't close on a second press, so the press opens the menu here,
/// and the press that only ended the last one opens nothing.
@MainActor
final class StatusMenuPresenter {
    enum Press: Equatable { case open, dismiss, ignore }

    private var tracking: NSMenu?
    private var lastTracking: ClosedRange<TimeInterval>?

    /// A click outside a popup can end native tracking before AppKit delivers
    /// that same down to the status button. Compare the press, not its delivery
    /// time: a fresh third click must work immediately. Keyboard and VoiceOver
    /// actions do not need a mouse event.
    nonisolated static func press(tracking: Bool, mouseDownAt: TimeInterval?,
                                  lastTracking: ClosedRange<TimeInterval>?) -> Press {
        if let mouseDownAt, lastTracking?.contains(mouseDownAt) == true { return .ignore }
        return tracking ? .dismiss : .open
    }

    /// Opens `make()` under `button`, or closes the menu it opened.
    func toggle(from button: NSStatusBarButton, menu make: () -> NSMenu) {
        let press = NSApp.currentEvent.flatMap { event -> TimeInterval? in
            guard event.type == .leftMouseDown || event.type == .rightMouseDown else { return nil }
            return event.timestamp
        }
        switch Self.press(tracking: tracking != nil, mouseDownAt: press, lastTracking: lastTracking) {
        case .ignore: return
        case .dismiss:
            tracking?.cancelTrackingWithoutAnimation()
            return
        case .open: break
        }
        let now = ProcessInfo.processInfo.systemUptime
        let start = press.flatMap { $0 > 0 && $0 <= now ? $0 : nil } ?? now
        let menu = make()
        tracking = menu
        let x = button.userInterfaceLayoutDirection == .rightToLeft ? button.bounds.maxX : button.bounds.minX
        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        button.highlight(true)
        // popUp returns after selection, Escape or an outside click.
        _ = menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: button)
        button.highlight(false)
        guard tracking === menu else { return } // cancelled: the item went away
        tracking = nil
        lastTracking = start...ProcessInfo.processInfo.systemUptime
    }

    /// Closes the open menu, if any, as the item goes away.
    func cancel() {
        let menu = tracking
        tracking = nil
        lastTracking = nil
        menu?.cancelTrackingWithoutAnimation()
    }
}
