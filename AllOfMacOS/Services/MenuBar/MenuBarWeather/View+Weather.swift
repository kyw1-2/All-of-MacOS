import AppKit
import SwiftUI

extension View {
    func weatherWell(radius: CGFloat) -> some View { modifier(WeatherWell(radius: radius)) }
}
