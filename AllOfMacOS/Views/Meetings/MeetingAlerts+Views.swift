import AppKit
import EventKit
import SwiftUI

struct MeetingAlertView: View {
    let event: PaletteSchedule.Event
    let join: (() -> Void)?
    let snooze: () -> Void
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "calendar.badge.clock").font(.system(size: AOMDisplaySize.alertGlyph, weight: .regular))
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityHidden(true)
                Text(event.title).font(.system(size: AOMDisplaySize.alertTitle, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(3)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.when(event, now: context.date)).font(AOMFont.pageTitle.weight(.regular)).foregroundStyle(.white.opacity(0.8))
                }
                if let location = event.location {
                    Text(location).font(AOMFont.title.weight(.regular)).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                }
                HStack(spacing: 12) {
                    if let join {
                        Button("Join", action: join).aomPrimaryButton().keyboardShortcut(.defaultAction).controlSize(.large)
                    }
                    Button("Remind in 1 Minute", action: snooze).controlSize(.large)
                    Button("Dismiss", action: dismiss).keyboardShortcut(.cancelAction).controlSize(.large)
                }
                .padding(.top, 10)
            }
            .padding(40)
            .frame(maxWidth: 640)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Meeting starting: \(event.title)")
    }

    static func when(_ event: PaletteSchedule.Event, now: Date) -> String {
        let seconds = Int(event.start.timeIntervalSince(now))
        let range = "\(PaletteSchedule.clock(event.start))–\(PaletteSchedule.clock(event.end))"
        if seconds > 0 { return "Starts in \(seconds / 60):\(String(format: "%02d", seconds % 60)) · \(range)" }
        return "Started · \(range)"
    }
}
