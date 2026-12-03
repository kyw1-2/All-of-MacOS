import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

/// One hour of the forecast (7.9).
public struct WeatherHour: Codable, Equatable {
    /// "2026-11-22T16:00", the city's local time.
    public let time: String
    public var temperature: Double
    public var rain: Int?
    public let code: Int
    public let isDay: Bool

    public init(time: String, temperature: Double, rain: Int? = nil, code: Int, isDay: Bool) {
        self.time = time; self.temperature = temperature; self.rain = rain; self.code = code; self.isDay = isDay
    }
}
