import AppKit
import Combine
import SwiftUI

// 7.27: the SwiftUI views of AOMUIVisibility.swift, moved out of Services/ so the
// service code holds no UI.

/// Owns refresh demand for the actual hosting window, not all AOM panels.
/// SwiftUI can keep a page mounted after orderOut, so onDisappear alone is
/// insufficient. No timer is needed to discover visibility changes.
public struct AOMWindowVisibilityReader: NSViewRepresentable {
    public let changed: (Bool) -> Void

    public func makeNSView(context: Context) -> WindowView {
        let view = WindowView()
        view.changed = changed
        return view
    }

    public func updateNSView(_ view: WindowView, context: Context) { view.changed = changed }
    public static func dismantleNSView(_ view: WindowView, coordinator: ()) { view.stop() }

    public final class WindowView: NSView {
        public var changed: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var reported = false
        private var pending: DispatchWorkItem?

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func viewDidHide() { super.viewDidHide(); scheduleUpdate() }
        public override func viewDidUnhide() { super.viewDidUnhide(); scheduleUpdate() }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()
            if let window {
                let center = NotificationCenter.default
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                             NSWindow.didDeminiaturizeNotification, NSWindow.didExposeNotification] {
                    observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.scheduleUpdate() }
                    })
                }
                observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleUpdate(closing: true) }
                })
                for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                    observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.scheduleUpdate() }
                    })
                }
            }
            scheduleUpdate()
        }

        private func scheduleUpdate(closing: Bool = false) {
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let visible = !closing && !NSApp.isHidden && !self.isHiddenOrHasHiddenAncestor && self.window.map {
                    AOMUIVisibility.isVisible(windowIsVisible: $0.isVisible,
                        isMiniaturized: $0.isMiniaturized, occlusionVisible: $0.occlusionState.contains(.visible))
                } == true
                self.report(visible)
            }
            pending = work
            // Keep model publications out of SwiftUI's view update transaction.
            DispatchQueue.main.async(execute: work)
        }

        private func report(_ visible: Bool) {
            guard reported != visible else { return }
            reported = visible
            changed?(visible)
        }

        private func removeObservers() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
        }

        public func stop() {
            pending?.cancel(); pending = nil
            removeObservers()
            if reported {
                reported = false
                let callback = changed
                DispatchQueue.main.async { callback?(false) }
            }
        }

        deinit {
            pending?.cancel()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }
    }
}
