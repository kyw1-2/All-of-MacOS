import AOMCore
import SwiftUI

/// 9.5: which apps rest at this moment, under their switch.
struct AppRestNowRow: View {
    @ObservedObject private var rest = AppRest.shared

    var body: some View {
        AOMSettingRow("Resting now", detail: rest.names.isEmpty ? "None" : ListFormatter.localizedString(byJoining: rest.names), indent: true) { EmptyView() }
    }

    static func words(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Right Away"
        case ..<60: "\(seconds) Seconds"
        case 60: "1 Minute"
        default: "\(seconds / 60) Minutes"
        }
    }
}
