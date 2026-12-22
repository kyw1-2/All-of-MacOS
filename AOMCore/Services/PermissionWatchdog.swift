import Foundation
import AppKit
import os

private let watchdogLog = AOMApp.log("permissions")

/// Watches the Accessibility (TCC) permission state while the app runs.
///
/// TCC grants can be invalidated between launches (rebuilds, app updates,
/// system upgrades) or revoked at runtime. Previously the app checked
/// `AXIsProcessTrusted()` exactly once at launch, so losing permission meant
/// gestures silently stopped working and the only fix was force-quitting and
/// relaunching. The watchdog closes that gap:
///
///   1. Detects permission loss and asks macOS to prompt for it again
///      (once per loss episode).
///   2. Detects recovery (the user re-grants in System Settings) and fires
///      `onRecovered` so all event taps / monitors re-register without an
///      app restart.
@MainActor
public final class PermissionWatchdog {
    public nonisolated static let accessibilityLost = Notification.Name("AOMAccessibilityLost")
    public nonisolated static let accessibilityRecovered = Notification.Name("AOMAccessibilityRecovered")

    /// Called on the main thread when Accessibility goes from missing to granted.
    public var onRecovered: (() -> Void)?

    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var trustListObserver: NSObjectProtocol?
    private let trustCheck: () -> Bool
    private let requestPrompt: () -> Void
    private let notifications: NotificationCenter
    private let workspaceNotifications: NotificationCenter
    public init(trustCheck: @escaping () -> Bool = { AXIsProcessTrusted() },
         requestPrompt: @escaping () -> Void = {
             let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
             _ = AXIsProcessTrustedWithOptions(options)
         },
         notifications: NotificationCenter = .default,
         workspaceNotifications: NotificationCenter? = nil) {
        self.trustCheck = trustCheck
        self.requestPrompt = requestPrompt
        self.notifications = notifications
        self.workspaceNotifications = workspaceNotifications ?? NSWorkspace.shared.notificationCenter
    }

    deinit {
        timer?.invalidate()
        if let activationObserver { notifications.removeObserver(activationObserver) }
        if let wakeObserver { workspaceNotifications.removeObserver(wakeObserver) }
        if let trustListObserver { DistributedNotificationCenter.default().removeObserver(trustListObserver) }
    }
    private var granted = true
    private var promptedForCurrentLoss = false
    private var consecutiveFailures = 0
    private var lastPromptTime: Date?
    private let minPromptInterval: TimeInterval = 60.0
    /// Seconds between idle checks while Accessibility is granted.
    public static let grantedInterval: TimeInterval = 60

    public func start() {
        guard timer == nil else { return }
        granted = trustCheck()
        promptedForCurrentLoss = !granted
        consecutiveFailures = granted ? 0 : 1
        schedule()
        activationObserver = notifications.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        wakeObserver = workspaceNotifications.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // 8.19 perf: the system posts this whenever the Accessibility list
        // changes, so a loss is seen at once and the idle poll can be slow.
        if notifications === NotificationCenter.default {
            trustListObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
                // TCC settles a moment after the notification.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.check() } }
            }
        }
        let accessState = granted ? "granted" : "missing"
        watchdogLog.info("Started (accessibility: \(accessState, privacy: .public))")
    }

    private func schedule() {
        // 8.19 perf: 10 → 60 s while granted (8,640 → 1,440 wakeups a day);
        // the trust-list notification, app activation and wake still check
        // at once. A missing grant keeps the 2 s pace.
        let interval: TimeInterval = granted && consecutiveFailures == 0 ? Self.grantedInterval : 2
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer?.tolerance = interval == Self.grantedInterval ? 15 : 0.2
    }

    public func check() {
        guard timer != nil else { return }
        defer { if timer != nil { schedule() } }
        let trusted = trustCheck()
        if trusted {
            consecutiveFailures = 0
            if !granted {
                granted = true
                promptedForCurrentLoss = false
                watchdogLog.notice("Accessibility recovered — re-registering monitors")
                notifications.post(name: Self.accessibilityRecovered, object: nil)
                onRecovered?()
            }
            return
        }

        consecutiveFailures += 1
        // Require at least 2 consecutive untrusted checks to avoid momentary flapping
        guard consecutiveFailures >= 2 else { return }

        if granted {
            granted = false
            watchdogLog.notice("Accessibility lost — prompting to re-grant")
            notifications.post(name: Self.accessibilityLost, object: nil)
            promptIfNeeded()
        } else if !promptedForCurrentLoss {
            promptIfNeeded()
        }
    }

    private func promptIfNeeded() {
        let now = Date()
        if let last = lastPromptTime, now.timeIntervalSince(last) < minPromptInterval {
            return
        }
        lastPromptTime = now
        promptedForCurrentLoss = true
        prompt()
    }

    private func prompt() {
        requestPrompt()
    }
}
