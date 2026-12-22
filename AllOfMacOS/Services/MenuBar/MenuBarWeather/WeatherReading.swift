import AOMCore
import AppKit
import SwiftUI

struct WeatherReading: Codable, Equatable {
    let cityID: Int
    var temperature: Double
    /// Nil when the provider left it out: the actual temperature stands in.
    var feelsLike: Double?
    var code: Int
    var isDay: Bool
    var low: Double?
    var high: Double?
    var rainChance: Int?
    let fetchedAt: Date
    var unit: MenuBarWeather.Unit
    /// The next hours' temperatures and rain chances, from the same request (Gemini 7.6 idea).
    var nextHours: [Double]? = nil
    var nextRain: [Int]? = nil
    // 7.9: what a weather app's card shows, from the same one request.
    var humidity: Int? = nil
    var windSpeed: Double? = nil
    var windDirection: Int? = nil
    var uvIndex: Double? = nil
    /// Local wall-clock times ("2026-11-22T07:18") in the city's time zone.
    var sunrise: String? = nil
    var sunset: String? = nil
    var hours: [WeatherHour]? = nil
    var days: [WeatherDay]? = nil
    /// 9.0: every hour the reading came with, those already past included.
    var timeline: [WeatherHour]? = nil
}

extension WeatherReading {
    /// 7.11: the same observation in another unit — 20 °C reads 68 °F, never
    /// "20°F" — so a unit switch shows at once and offline too. Wind follows
    /// (km/h with °C, mph with °F, as Open-Meteo is asked).
    func converted(to target: MenuBarWeather.Unit) -> WeatherReading {
        guard unit != target else { return self }
        // 7.32: typed functions, not a ternary of literal closures (4.9 s to type-check on CI).
        let toFahrenheit: Bool = target == .fahrenheit
        func degrees(_ value: Double) -> Double { toFahrenheit ? value * 9.0 / 5.0 + 32.0 : (value - 32.0) * 5.0 / 9.0 }
        func speed(_ value: Double) -> Double { toFahrenheit ? value / 1.609344 : value * 1.609344 }
        var out = self
        out.temperature = degrees(temperature)
        out.feelsLike = feelsLike.map(degrees)
        out.low = low.map(degrees)
        out.high = high.map(degrees)
        out.nextHours = nextHours?.map(degrees)
        out.windSpeed = windSpeed.map(speed)
        func converted(_ hour: WeatherHour) -> WeatherHour { var hour = hour; hour.temperature = degrees(hour.temperature); return hour }
        out.hours = hours?.map(converted)
        out.timeline = timeline?.map(converted)
        out.days = days?.map { day in var day = day; day.high = degrees(day.high); day.low = degrees(day.low); return day }
        out.unit = target
        return out
    }
}
