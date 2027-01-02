import AOMCore
import SwiftUI

/// The one notice the Automation list shows when none of its automations can
/// run: Accessibility or Input Monitoring is missing, or AOM is paused (e.6:
/// at the top of the affected section, one sentence, one verb button). Shows
/// nothing while everything can run.
///
/// 9.2: of AOM's state it hears only whether AOM is paused, not every change;
/// a pause made in another window is told, not looked for.
struct AutomationStatusNotice: View {
    @ObservedObject var shell: AOMShellModel
    let toggleEngine: () -> Void
    @ObservedObject private var access = AOMAccessWatch.shared
    @State private var automationPause: TriggerSuppression.GlobalPause?

    var body: some View {
        VStack(spacing: 0) {
            // Always present, so the accesses are followed while no notice shows.
            Color.clear.frame(height: 0)
            if access.entries.isEmpty, !PresetManager.isUIPreview {
                AOMStatusStrip(tone: .neutral, text: "Checking Automation access…", actionTitle: nil, action: {})
            } else if let permission = access.blocking {
                AOMStatusStrip(tone: .warning,
                               text: permission.attentionSentence,
                               detail: permission.attentionDetail, actionTitle: "Allow…") { _ = permission.openSettings() }
            } else if !shell.engineOn {
                AOMStatusStrip(tone: .neutral, text: automationPause != nil
                               ? "AOM is paused. Automations also have a separate pause." : "AOM is paused.", detail: nil,
                               actionTitle: "Resume AOM") {
                    if !shell.engineOn { toggleEngine() }
                }
            } else if let pause = automationPause {
                let title = pause.recordingMacro ? "Automations paused for macro recording" : "Automations are paused"
                AOMStatusStrip(tone: .neutral,
                               text: [title, pause.detail].filter { !$0.isEmpty }.joined(separator: " · "),
                               detail: nil, actionTitle: pause.recordingMacro ? nil : "Resume Automations") {
                    guard shell.engineOn, !pause.recordingMacro else { return }
                    TriggerSuppression.shared.resumeGlobalPause(matching: pause)
                }
            }
        }
        // Only while the Automation page is selected and on screen.
        .aomVisibleTask { await AOMAccessWatch.shared.follow() }
        .onReceive(TriggerSuppression.shared.globalPauses) { if $0 != automationPause { automationPause = $0 } }
    }
}
