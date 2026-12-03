import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

public enum WeatherError: Error, Equatable {
    case offline
    case limited(until: Date)
    case failed(String)

    public var message: String {
        switch self {
        case .offline: return "No connection"
        case .limited(let until): return "Open-Meteo asked AOM to wait until \(until.formatted(date: .omitted, time: .shortened))"
        case .failed(let reason): return reason
        }
    }
}
