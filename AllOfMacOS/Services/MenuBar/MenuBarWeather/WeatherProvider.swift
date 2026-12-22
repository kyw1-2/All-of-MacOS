import AOMCore
import AppKit
import SwiftUI

/// Where readings come from: Open-Meteo, or a stand-in in tests.
struct WeatherProvider {
    var search: (String) async throws -> [WeatherCity]
    var fetch: (WeatherCity, MenuBarWeather.Unit) async throws -> WeatherReading

    static let openMeteo = WeatherProvider(
        search: { name in
            var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            parts.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "10"),
                                .init(name: "language", value: Locale.current.language.languageCode?.identifier ?? "en"),
                                .init(name: "format", value: "json")]
            return try MenuBarWeather.parseCities(try await request(parts.url!))
        },
        fetch: { city, unit in
            var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            parts.queryItems = [.init(name: "latitude", value: String(city.latitude)), .init(name: "longitude", value: String(city.longitude)),
                                .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m,wind_direction_10m,uv_index"),
                                .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
                                .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day"),
                                // 9.0: the hours behind too, so Today's bar has the whole day.
                                .init(name: "past_hours", value: "24"), .init(name: "forecast_hours", value: "36"),
                                .init(name: "forecast_days", value: "7"), .init(name: "timezone", value: city.timezone),
                                .init(name: "temperature_unit", value: unit == .fahrenheit ? "fahrenheit" : "celsius"),
                                .init(name: "wind_speed_unit", value: unit == .fahrenheit ? "mph" : "kmh")]
            return try MenuBarWeather.parseForecast(try await request(parts.url!), city: city, unit: unit, now: Date())
        })

    private static func request(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("AllOfMacOS-Weather", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WeatherError.failed("No answer") }
            if http.statusCode == 429 {
                throw WeatherError.limited(until: MenuBarWeather.retryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: Date()))
            }
            guard (200..<300).contains(http.statusCode) else { throw WeatherError.failed("Open-Meteo answered \(http.statusCode)") }
            return data
        } catch let error as URLError {
            // A request AOM cancelled (city or unit changed) is not a failure.
            if error.code == .cancelled { throw CancellationError() }
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed:
                throw WeatherError.offline
            default: throw WeatherError.failed(ConnectFailureReason.classify(error, host: "Open-Meteo").title)
            }
        }
    }
}
