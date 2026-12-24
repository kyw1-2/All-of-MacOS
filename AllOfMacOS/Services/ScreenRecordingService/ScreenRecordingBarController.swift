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

@MainActor
final class ScreenRecordingBarController: NSObject {
    static let shared = ScreenRecordingBarController()

    private var panel: NSPanel?
    private var regionBorder: NSPanel?

    /// Wider than the bar, which grows with "PAUSED", an hour or "Discard?";
    /// what is clear of the panel lets clicks through.
    private static let size = CGSize(width: 440, height: 44)

    /// 9.3.1: on the display that is recorded, where its border is. It came up
    /// on the one with the keyboard, which may be another.
    func show(for recording: CGRect) {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: Self.size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            AOMHUDWindow.configure(p)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: ScreenRecordingBarView())
            panel = p
        }

        func covered(_ screen: NSScreen) -> CGFloat {
            let part = screen.sckFrame.intersection(recording)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let panel, let screen = NSScreen.screens.max(by: { covered($0) < covered($1) }) ?? NSScreen.main else { return }

        let frame = NSRect(
            x: screen.visibleFrame.midX - Self.size.width / 2,
            y: screen.visibleFrame.maxY - 56,
            width: Self.size.width,
            height: Self.size.height
        )
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    /// The caller only shows this once the stream excludes our app. The
    /// border is passive and its two-point stroke stays outside the region.
    func showRegionBorder(_ recording: CGRect) {
        guard let primaryTop = NSScreen.screens.first?.frame.maxY else { return }
        let frame = CGRect(x: recording.minX, y: primaryTop - recording.maxY,
                           width: recording.width, height: recording.height).insetBy(dx: -2, dy: -2)
        let border = AOMHUDWindow.passivePanel(size: frame.size, level: .floating)
        border.sharingType = .none
        border.contentView = NSHostingView(rootView:
            Rectangle().strokeBorder(AOMColor.recording, lineWidth: 2).accessibilityHidden(true))
        hideRegionBorder()
        regionBorder = border
        border.setFrame(frame, display: true)
        border.orderFrontRegardless()
        NotificationCenter.default.addObserver(self, selector: #selector(screenLayoutChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screenLayoutChanged(_ note: Notification) { hideRegionBorder() }

    private func hideRegionBorder() {
        regionBorder?.orderOut(nil)
        regionBorder = nil
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func hide() {
        hideRegionBorder()
        panel?.orderOut(nil)
        // 9.2: the bar follows the recorder for as long as it is there.
        panel = nil
    }
}
