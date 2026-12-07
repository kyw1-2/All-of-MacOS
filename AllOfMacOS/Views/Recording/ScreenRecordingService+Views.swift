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

// 7.27: the SwiftUI views of ScreenRecordingService.swift, moved out of Services/ so the
// service code holds no UI.

struct ScreenRecordingBarView: View {
    @ObservedObject var service = ScreenRecordingService.shared
    @State private var isPulsing = false

    private var formattedTime: String { AOMFormatters.clock(service.elapsedSeconds) }

    var body: some View {
        HStack(spacing: 10) {
            // Pulsing Red REC indicator
            HStack(spacing: 5) {
                Circle()
                    .fill(AOMColor.recording)
                    .frame(width: 9, height: 9)
                    .opacity(isPulsing ? 1.0 : 0.3)
                    .animation(AOMMotion.resolve(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)), value: isPulsing)
                Text(service.isPaused ? "PAUSED" : "REC")
                    .font(AOMFont.caption.weight(.bold))
                    .foregroundStyle(AOMColor.dangerText)
            }
            .onAppear { isPulsing = true }

            Text(formattedTime)
                .font(AOMFont.section.monospacedDigit())
                .foregroundStyle(AOMColor.text)
                .contentTransition(.numericText())
                .accessibilityLabel("\(service.isPaused ? "Paused" : "Recording"), \(FocusDurationFormat.spoken(TimeInterval(service.elapsedSeconds)))")

            Spacer(minLength: 0)

            Button { service.restartRecording() } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(AOMFont.callout.weight(.semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Restart — discard this take and record the same area again")
            .accessibilityLabel("Restart recording")
            Button { service.togglePause() } label: {
                Image(systemName: service.isPaused ? "play.fill" : "pause.fill")
                    .font(AOMFont.body.weight(.semibold))
            }
            .buttonStyle(.plain)
            .help(service.isPaused ? "Resume Recording" : "Pause Recording")
            .accessibilityLabel(service.isPaused ? "Resume Recording" : "Pause Recording")

            // Finish Recording button
            Button {
                Task { try? await service.stopRecording() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                    Text("Stop")
                        .font(AOMFont.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(AOMColor.recording, in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop Recording (Esc)")

            // Cancel button
            Button {
                service.cancelRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Discard Recording")
            .accessibilityLabel("Discard Recording")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .aomFloatingSurface(.hud, radius: 22)
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
    }
}
