import AOMCore
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

struct ScreenRecordingBarView: View {
    @ObservedObject var service = ScreenRecordingService.shared
    /// 7.40.1: the ✕ was clicked once and is waiting for a second click.
    @State private var confirmingDiscard = false
    @State private var discardToken = UUID()
    static let discardWindow: Double = 3

    private var formattedTime: String { AOMFormatters.clock(service.elapsedSeconds) }

    var body: some View {
        HStack(spacing: 10) {
            // Recording stays readable without a repeating animation.
            HStack(spacing: 5) {
                Circle()
                    .fill(AOMColor.recording)
                    .frame(width: 9, height: 9)
                Text(service.isPaused ? "PAUSED" : "REC")
                    .aomText(AOMFont.caption.weight(.bold), AOMColor.dangerText)
            }

            Text(formattedTime)
                .aomText(AOMFont.section.monospacedDigit(), AOMColor.text)
                .contentTransition(.numericText())
                .accessibilityLabel("\(service.isPaused ? "Paused" : "Recording"), \(FocusDurationFormat.spoken(TimeInterval(service.elapsedSeconds)))")

            Spacer(minLength: 0)

            Button { service.restartRecording() } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(AOMFont.callout.weight(.semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LauncherChipPressStyle())
            .help("Restart — discard this take and record the same area again")
            .accessibilityLabel("Restart recording")
            Button { service.togglePause() } label: {
                Image(systemName: service.isPaused ? "play.fill" : "pause.fill")
                    .font(AOMFont.body.weight(.semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .contentTransition(.symbolEffect(.replace))
                    .aomAnimation(.quick, value: service.isPaused)
            }
            .buttonStyle(LauncherChipPressStyle())
            .help(service.isPaused ? "Resume Recording" : "Pause Recording")
            .accessibilityLabel(service.isPaused ? "Resume Recording" : "Pause Recording")

            // Finish Recording button
            Button {
                Task { try? await service.stopRecording() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .aomText(AOMFont.badge, .white)
                    Text("Stop")
                        .aomText(AOMFont.caption.weight(.bold), .white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(AOMColor.recording, in: Capsule())
            }
            .buttonStyle(LauncherChipPressStyle())
            .help("Stop and Save Recording")

            // Cancel button. 7.40.1: the first click asks ("Discard?") and a
            // second within a few seconds discards; one stray click near Stop
            // threw the take away. The bar is a floating panel, so it asks in
            // place rather than with a dialog.
            Button {
                if confirmingDiscard {
                    confirmingDiscard = false
                    service.cancelRecording()
                } else {
                    confirmingDiscard = true
                    let token = UUID(); discardToken = token
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(Self.discardWindow))
                        if discardToken == token { confirmingDiscard = false }
                    }
                }
            } label: {
                if confirmingDiscard {
                    Text("Discard?")
                        .aomText(AOMFont.caption.weight(.bold), .white)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(AOMColor.danger, in: Capsule())
                } else {
                    Image(systemName: "xmark")
                        .aomText(AOMFont.badge.weight(.bold), .secondary)
                        .frame(width: 20, height: 20)
                        .background(AOMColor.chromeHover, in: Circle())
                }
            }
            .buttonStyle(LauncherChipPressStyle())
            .help(confirmingDiscard ? "Click again to discard the recording" : "Discard Recording")
            .accessibilityLabel(confirmingDiscard ? "Confirm Discard Recording" : "Discard Recording")
            .onChange(of: service.isRecording) { _, recording in if !recording { confirmingDiscard = false } }
        }
        // 9.3.1: as wide as its words. In 300 points "Discard?" and "PAUSED"
        // were cut off.
        .frame(minWidth: 272)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .aomFloatingSurface(.hud, radius: AOMRadius.panel)
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        .fixedSize()
    }
}
