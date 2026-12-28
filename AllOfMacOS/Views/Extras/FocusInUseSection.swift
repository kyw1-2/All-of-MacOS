import AOMCore
import SwiftUI

/// 9.4 (E2), on Focus: who has the camera or the microphone on.
struct FocusInUseSection: View {
    var body: some View {
        AOMModuleSection("Camera and Microphone",
                   help: "macOS says which app records, and of a camera only that it is on. Its app is worked out from who records and who is in front, so it is said as “Probably”. AOM’s own mirror and recordings aren’t told.") {
            AOMExtraSwitchRow(.inUseAlerts)
            AOMExtraOptions(.inUseAlerts) {
                AOMStoredToggleRow("The camera", detail: "Turned on and off, and probably by which app", symbol: "video", key: InUseAlerts.cameraKey, usual: true)
                AOMStoredToggleRow("The microphone", detail: "Turned on and off, and by which app", symbol: "mic", key: InUseAlerts.microphoneKey, usual: false)
                AOMExtraAppsRow("Quiet for these apps", empty: "Every app is told", list: InUseAlerts.quiet)
            }
        }
    }
}
