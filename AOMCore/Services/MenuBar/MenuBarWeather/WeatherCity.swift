import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

/// 7.6 (Codex W01; Raycast Weather, Menubar Weather): the weather of one
/// city you choose, in a menu bar item of its own ("☁ 6°"), with the
/// details a click away. It needs no permission: no location, no
/// Accessibility, no Screen Recording. Only the chosen city's coordinates go
/// to Open-Meteo (free, no key, CC BY 4.0 — credited in the menu); a city
/// search sends only the name typed.
///
/// A reading is kept for 30 minutes; requests are coalesced, a reply for a
/// city you have since changed is dropped, a 429 waits for its Retry-After,
/// and waking the Mac refreshes only a stale reading. Offline, the last
/// reading stays with its time; with none, the item says so.
public struct WeatherCity: Codable, Equatable, Identifiable, Hashable {
    public let id: Int
    public let name: String
    public var admin: String?
    public var country: String?
    public var timezone: String
    public let latitude: Double
    public let longitude: Double

    /// "Seoul, Seoul, South Korea" — region and country tell same names apart.
    public var label: String { [name, admin, country].compactMap { $0 }.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }

    public init(id: Int, name: String, admin: String? = nil, country: String? = nil, timezone: String, latitude: Double,
                longitude: Double) {
        self.id = id; self.name = name; self.admin = admin; self.country = country; self.timezone = timezone
        self.latitude = latitude; self.longitude = longitude
    }
}
