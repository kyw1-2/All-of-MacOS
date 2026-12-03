import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

/// One day of the forecast (7.9).
public struct WeatherDay: Codable, Equatable {
    /// "2026-11-22".
    public let date: String
    public let code: Int
    public var high: Double
    public var low: Double
    public var rain: Int?

    public init(date: String, code: Int, high: Double, low: Double, rain: Int? = nil) {
        self.date = date; self.code = code; self.high = high; self.low = low; self.rain = rain
    }
}
