import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

struct WeatherReading: Codable, Equatable {
    let cityID: Int
    var temperature: Double
    /// Nil when the provider left it out: the actual temperature stands in.
    var feelsLike: Double?
    let code: Int
    let isDay: Bool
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
}

extension WeatherReading {
    /// 7.11: the same observation in another unit — 20 °C reads 68 °F, never
    /// "20°F" — so a unit switch shows at once and offline too. Wind follows
    /// (km/h with °C, mph with °F, as Open-Meteo is asked).
    func converted(to target: MenuBarWeather.Unit) -> WeatherReading {
        guard unit != target else { return self }
        let degrees: (Double) -> Double = target == .fahrenheit ? { $0 * 9 / 5 + 32 } : { ($0 - 32) * 5 / 9 }
        let speed: (Double) -> Double = target == .fahrenheit ? { $0 / 1.609344 } : { $0 * 1.609344 }
        var out = self
        out.temperature = degrees(temperature)
        out.feelsLike = feelsLike.map(degrees)
        out.low = low.map(degrees)
        out.high = high.map(degrees)
        out.nextHours = nextHours?.map(degrees)
        out.windSpeed = windSpeed.map(speed)
        out.hours = hours?.map { hour in var hour = hour; hour.temperature = degrees(hour.temperature); return hour }
        out.days = days?.map { day in var day = day; day.high = degrees(day.high); day.low = degrees(day.low); return day }
        out.unit = target
        return out
    }
}
