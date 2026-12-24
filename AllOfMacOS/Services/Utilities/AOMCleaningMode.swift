import AOMCore
import AppKit
import SwiftUI

/// 9.0: wipe the keyboard, trackpad and screen without typing into anything
/// (KeyboardCleanTool, CleanLock). Every display goes black and every key,
/// click and scroll is swallowed until the time is up. Holding Esc for two
/// seconds ends it early; a cloth never does that. Nothing is recorded: the
/// events are dropped, and only Esc's code is looked at.
@MainActor
final class AOMCleaningMode: ObservableObject {
    static let shared = AOMCleaningMode()
    nonisolated static let escape: Int64 = 53
    /// How long Esc is held to end early.
    static let holdSeconds: Double = 2
    /// Always ends by itself, so a Mac is never left locked.
    static let lengths = [30, 60, 120]
    static let standardLength = 60

    @Published private(set) var endsAt: Date?
    @Published private(set) var escapeHeldSince: Date?
    private var windows: [NSWindow] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var clock: Timer?

    var isOn: Bool { endsAt != nil }

    /// Pure: whether Esc has been down long enough.
    nonisolated static func holdEnds(since: Date?, now: Date) -> Bool {
        since.map { now.timeIntervalSince($0) >= holdSeconds } ?? false
    }

    func start(seconds: Int = standardLength) {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard AOMPermission.accessibility.status == .granted, installTap() else {
            GestureHUD.shared.show(title: "Cleaning Mode", detail: "Allow Accessibility first", icon: "hand.raised.fill", kind: .permission)
            _ = AOMPermission.accessibility.openSettings()
            return
        }
        endsAt = Date().addingTimeInterval(TimeInterval(seconds))
        windows = NSScreen.screens.enumerated().map { index, screen in cover(screen, main: index == 0) }
        windows.forEach { $0.orderFrontRegardless() }
        NSCursor.hide()
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated { AOMCleaningMode.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func stop() {
        guard isOn else { return }
        clock?.invalidate()
        clock = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        endsAt = nil
        escapeHeldSince = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        NSCursor.unhide()
    }

    private func tick() {
        let now = Date()
        if let endsAt, endsAt <= now || Self.holdEnds(since: escapeHeldSince, now: now) { stop() }
    }

    private func cover(_ screen: NSScreen, main: Bool) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .screenSaver
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if main { window.contentView = NSHostingView(rootView: AOMCleaningView(mode: self)) }
        window.setFrame(screen.frame, display: false)
        return window
    }

    private func installTap() -> Bool {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        // 14: the media keys' system-defined events, which have no CGEventType case.
        let mask = types.reduce(CGEventMask(1) << 14) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, _ in
            // macOS turns a slow tap off; turn it on again rather than let keys through.
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { AOMCleaningMode.shared.enableTap() }
                return nil
            }
            if event.getIntegerValueField(.keyboardEventKeycode) == AOMCleaningMode.escape, type == .keyDown || type == .keyUp {
                MainActor.assumeIsolated { AOMCleaningMode.shared.escape(down: type == .keyDown) }
            }
            return nil
        }, userInfo: nil) else { return false }
        let added = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), added, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = added
        return true
    }

    private func enableTap() { if let tap, isOn { CGEvent.tapEnable(tap: tap, enable: true) } }

    private func escape(down: Bool) {
        if !down { escapeHeldSince = nil } else if escapeHeldSince == nil { escapeHeldSince = Date() }
    }
}

struct AOMCleaningView: View {
    @ObservedObject var mode: AOMCleaningMode

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = max(0, mode.endsAt.map { $0.timeIntervalSince(context.date) } ?? 0)
            VStack(spacing: AOMSpace.x5) {
                AOMTitleMark("lock.display", font: .system(size: AOMDisplaySize.glyph), color: .white)
                Text(AOMIslandModel.clock(Int(left.rounded(.up))))
                    .font(AOMFont.ringClock)
                    .contentTransition(.numericText(countsDown: true))
                VStack(spacing: AOMSpace.x1) {
                    Text("Cleaning Mode").font(AOMFont.focus)
                    Text(mode.escapeHeldSince == nil ? "Keys, clicks and scrolling do nothing. Hold Esc for 2 seconds to finish."
                         : "Keep holding Esc")
                        .font(AOMFont.section)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .accessibilityElement(children: .combine)
    }
}
