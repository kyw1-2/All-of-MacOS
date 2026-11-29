import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

/// One hour of the forecast (7.9).
struct WeatherHour: Codable, Equatable {
    /// "2026-11-22T16:00", the city's local time.
    let time: String
    var temperature: Double
    var rain: Int?
    let code: Int
    let isDay: Bool
}
