import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

/// One day of the forecast (7.9).
struct WeatherDay: Codable, Equatable {
    /// "2026-11-22".
    let date: String
    let code: Int
    var high: Double
    var low: Double
    var rain: Int?
}
