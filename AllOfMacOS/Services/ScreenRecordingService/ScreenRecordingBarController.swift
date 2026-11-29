import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

// 7.27: split out of ScreenRecordingService.swift (one type per file).

@MainActor
final class ScreenRecordingBarController: NSObject {
    static let shared = ScreenRecordingBarController()

    private var panel: NSPanel?
    private var keyMonitor: Any?

    func show() {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 44),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: ScreenRecordingBarView())
            panel = p
        }

        guard let panel, let screen = NSScreen.main else { return }

        let frame = NSRect(
            x: screen.visibleFrame.midX - 150,
            y: screen.visibleFrame.maxY - 56,
            width: 300,
            height: 44
        )
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()

        // 7.27: a second show() replaced the monitor without removing it.
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 { // ESC to stop
                Task { @MainActor in
                    try? await ScreenRecordingService.shared.stopRecording()
                }
            }
        }
    }

    func hide() {
        panel?.orderOut(nil)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
