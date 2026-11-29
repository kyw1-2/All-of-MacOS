import AppKit
import SwiftUI

// 7.27: split out of MenuBarWeather.swift (one type per file).

extension View {
    func weatherWell(radius: CGFloat) -> some View { modifier(WeatherWell(radius: radius)) }
}
