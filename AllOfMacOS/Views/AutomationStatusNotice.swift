import AOMCore
import SwiftUI

/// The one notice the Automation list shows when none of its automations can
/// run: Accessibility or Input Monitoring is missing, or AOM is paused (e.6:
/// at the top of the affected section, one sentence, one verb button). Shows
/// nothing while everything can run. The existing visible-only permission
/// refresh also picks up pause changes made by other windows.
struct AutomationStatusNotice: View {
    @EnvironmentObject private var appState: AppState
    @State private var blocking: AOMPermission?
    @State private var automationPause: TriggerSuppression.GlobalPause?

    var body: some View {
        VStack(spacing: 0) {
            // Always present, so the polling task runs while no notice shows.
            Color.clear.frame(height: 0)
            if let permission = blocking {
                // 6.2: one slim line; the full sentence is its tooltip.
                let sentence = permission.attentionSentence
                let cut = sentence.range(of: ". ")
                AOMStatusStrip(tone: .warning,
                               text: cut.map { String(sentence[..<$0.lowerBound]) } ?? sentence,
                               detail: permission.attentionDetail, actionTitle: "Allow…") { _ = permission.openSettings() }
            } else if !appState.globalEnabled {
                AOMStatusStrip(tone: .neutral, text: "AOM is paused",
                               detail: automationPause != nil ? "Automations have a separate pause." : nil,
                               actionTitle: "Resume AOM") {
                    if !appState.globalEnabled { appState.toggleGlobalEnabled() }
                }
            } else if let pause = automationPause {
                AOMStatusStrip(tone: .neutral,
                               text: pause.recordingMacro ? "Automations paused for macro recording" : "Automations are paused",
                               detail: pause.detail, actionTitle: pause.recordingMacro ? nil : "Resume Automations") {
                    guard appState.globalEnabled, !pause.recordingMacro else { return }
                    TriggerSuppression.shared.resumeGlobalPause(matching: pause)
                    refresh()
                }
            }
        }
        // Only while the Automation page is selected and on screen.
        .aomVisibleTask {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func refresh() {
        let missing = AOMPermission.required.first { permission in
            guard permission == .accessibility || permission == .inputMonitoring else { return false }
            let status = AOMPermissionCache.status(permission)
            return status == .denied || status == .notDetermined
        }
        if missing != blocking { blocking = missing }
        let current = TriggerSuppression.shared.globalPause
        if current != automationPause { automationPause = current }
    }
}
