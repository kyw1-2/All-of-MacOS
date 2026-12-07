import AppKit
import EventKit
import SwiftUI

// 7.27: the SwiftUI views of MeetingAlerts.swift, moved out of Services/ so the
// service code holds no UI.

struct MeetingAlertView: View {
    let event: PaletteSchedule.Event
    let join: (() -> Void)?
    var record: (() -> Void)? = nil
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
                    Text(Self.when(event, now: context.date)).font(.title2).foregroundStyle(.white.opacity(0.8))
                }
                if let location = event.location {
                    Text(location).font(.title3).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                }
                HStack(spacing: 12) {
                    if let join {
                        Button("Join", action: join).keyboardShortcut(.defaultAction).controlSize(.large)
                    }
                    if let record {
                        Button(join == nil ? "Record" : "Join and Record", action: record).controlSize(.large)
                            .help("Record the mic and the call, then transcribe on this Mac")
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

struct MeetingRecordOfferView: View {
    let title: String
    let record: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.mic").font(.title2).foregroundStyle(AOMColor.recording)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Record “\(title)”?").font(AOMFont.section).lineLimit(1)
                Text("Mic on during this meeting. Transcripts stay on this Mac.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary).lineLimit(2)
            }
            VStack(spacing: 4) {
                Button("Record", action: record).keyboardShortcut(.defaultAction)
                Button("Not Now", action: dismiss)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Record \(title)?")
    }
}
