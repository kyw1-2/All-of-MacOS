import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import IOKit.hid
import os
import QuartzCore
import SwiftUI

/// TCC answers (Accessibility, Input Monitoring, Screen Recording,
/// Microphone) are IPC round trips, and views read them while rendering —
/// several did in a `@State` initial value, which runs on every parent
/// render. Views read this cache instead: the first read asks synchronously,
/// later reads return the last answer and refresh it in the background at
/// most every 2 s. Code that acts on a permission (requests, starts a tap)
/// keeps asking `status` directly.
public enum AOMPermissionCache {
    private static let entries = OSAllocatedUnfairLock<[AOMPermission: (status: AOMPermissionStatus, at: CFTimeInterval)]>(initialState: [:])
    private static let inFlight = OSAllocatedUnfairLock<Set<AOMPermission>>(initialState: [])
    public static let maximumAge: CFTimeInterval = 2

    public static func status(_ permission: AOMPermission) -> AOMPermissionStatus {
        let now = CACurrentMediaTime()
        if let entry = entries.withLock({ $0[permission] }) {
            if now - entry.at > maximumAge { refresh(permission) }
            return entry.status
        }
        return read(permission)
    }

    /// Asks now and keeps the answer for everyone else. An IPC round trip:
    /// a caller that can wait asks on a background thread.
    @discardableResult
    public static func read(_ permission: AOMPermission) -> AOMPermissionStatus {
        let status = permission.status
        entries.withLock { $0[permission] = (status, CACurrentMediaTime()) }
        return status
    }

    public static var accessibilityTrusted: Bool { status(.accessibility) == .granted }
    public static var screenRecordingGranted: Bool { status(.screenRecording) == .granted }

    private static func refresh(_ permission: AOMPermission) {
        guard inFlight.withLock({ $0.insert(permission).inserted }) else { return }
        DispatchQueue.global(qos: .utility).async {
            read(permission)
            _ = inFlight.withLock { $0.remove(permission) }
        }
    }
}

/// The public APIs expose four permission states. Other TCC grants are
/// scoped to a target app or individual file and cannot be reliably aggregated.
public enum AOMPermission: String, CaseIterable, Identifiable, Sendable {
    case accessibility, inputMonitoring, screenRecording, microphone
    case automation, filesAndFolders, clipboard, fullDiskAccess

    public var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        case .screenRecording: "Screen & System Audio Recording"
        case .microphone: "Microphone"
        case .automation: "Automation"
        case .filesAndFolders: "Files & Folders"
        case .clipboard: "Pasteboard"
        case .fullDiskAccess: "Full Disk Access"
        }
    }
    public var explanation: String {
        switch self {
        case .accessibility: "Move windows, send keys and run gesture actions"
        case .inputMonitoring: "Detect global key combinations and key sequences"
        case .screenRecording: "Capture screens, windows and recordings"
        case .microphone: "Record sound when Microphone is selected"
        case .automation: "Optional AppleScript control of other applications"
        case .filesAndFolders: "Protected folders used as save destinations"
        case .clipboard: "macOS may request consent when accessing pasted data"
        case .fullDiskAccess: "Optional for protected files used by advanced custom actions"
        }
    }
    /// 7.23 (DeepSeek design reference §2.4, AppCleaner): what stops working
    /// without this access, in one sentence — said where access is missing.
    public var failureConsequence: String {
        switch self {
        case .accessibility: "Window moves, typed snippets and gesture actions do nothing"
        case .inputMonitoring: "Hotkeys and typed abbreviations are not noticed"
        case .screenRecording: "Screenshots show only the desktop and recordings stay black"
        case .microphone: "Recordings have no voice and dictation hears nothing"
        case .automation: "Actions that control other apps by AppleScript fail"
        case .filesAndFolders: "Saving into Desktop, Documents or Downloads can fail"
        case .clipboard: "macOS asks again before AOM reads what you copied"
        case .fullDiskAccess: "Some leftovers of uninstalled apps stay behind and protected folders can't be scanned"
        }
    }
    public var icon: String {
        switch self {
        case .accessibility: "figure.stand"
        case .inputMonitoring: "keyboard"
        case .screenRecording: "record.circle"
        case .microphone: "mic.fill"
        case .automation: "gearshape.2.fill"
        case .filesAndFolders: "folder.fill"
        case .clipboard: "doc.on.clipboard"
        case .fullDiskAccess: "externaldrive.fill"
        }
    }
    public var essential: Bool {
        switch self {
        case .accessibility, .inputMonitoring, .screenRecording: true
        case .microphone: [.microphone, .computerAndMicrophone].contains(CaptureSettings.recordingAudioSource)
        default: false
        }
    }
    public var status: AOMPermissionStatus {
        switch self {
        case .accessibility:
            AXIsProcessTrusted() ? .granted : .denied
        case .inputMonitoring:
            // Checks event-listening capability, not existence of a Settings row.
            // Accessibility can also cause macOS to return Granted here.
            switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
            case kIOHIDAccessTypeGranted: .granted
            case kIOHIDAccessTypeDenied: .denied
            default: .notDetermined
            }
        case .screenRecording:
            CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .denied, .restricted: .denied
            case .notDetermined: .notDetermined
            @unknown default: .notDetermined
            }
        case .fullDiskAccess:
            // 7.23: opening (never reading) a file only Full Disk Access
            // reaches is the one read-only test; anything else is unknown.
            Self.fullDiskAccessGranted.map { $0 ? .granted : .denied } ?? .manualReview
        case .automation, .filesAndFolders, .clipboard:
            .manualReview
        }
    }

    /// True when a file only Full Disk Access reaches can be opened, false
    /// when macOS refuses it, nil when the probe file isn't there.
    public static var fullDiskAccessGranted: Bool? {
        let probes = ["/Library/Application Support/com.apple.TCC/TCC.db",
                      NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"]
        for path in probes where FileManager.default.fileExists(atPath: path) {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            if errno == EPERM || errno == EACCES { return false }
        }
        return nil
    }
    public static func screenPane(major: Int) -> String {
        major >= 26 ? "Privacy_AudioCapture" : "Privacy_ScreenCapture"
    }
    public var paneName: String {
        switch self {
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .screenRecording: Self.screenPane(major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        case .microphone: "Privacy_Microphone"
        case .automation: "Privacy_Automation"
        case .filesAndFolders: "Privacy_FilesAndFolders"
        case .clipboard: "Privacy_Pasteboard"
        case .fullDiskAccess: "Privacy_AllFiles"
        }
    }
    public var systemSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(paneName)")!
    }
    public static var required: [Self] { allCases.filter(\.essential) }
    public static var optional: [Self] {
        allCases.filter { !$0.essential &&
            ($0 != .clipboard || ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15)
        }
    }
    public func openSettings() -> Bool {
        if NSWorkspace.shared.open(systemSettingsURL) { return true }
        return NSWorkspace.shared.open(URL(string:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
    }
}

public enum AOMPermissionStatus: Equatable, Sendable {
    case granted, denied, notDetermined, manualReview
    public var label: String { aomLabelMetadata.label }

    private var aomLabelMetadata: (label: String, symbol: String) {
        switch self {
        case .granted: return ("Available", "checkmark.circle.fill")
        case .denied: return ("Needs Setup", "exclamationmark.circle.fill")
        case .notDetermined: return ("Not Requested", "questionmark.circle")
        case .manualReview: return ("Check Manually", "info.circle")
        }
    }
    public var symbol: String { aomLabelMetadata.symbol }
    public var tint: Color {
        switch self {
        case .granted: .green
        case .denied: .orange
        case .notDetermined, .manualReview: .secondary
        }
    }
}

/// Read-only transition classification, suitable for deterministic tests.
/// Never modifies TCC.db or attempts to grant/revoke permissions on behalf
/// of the user. The OS remains the sole authority for actual access.
public struct AOMPermissionChange: Equatable {
    public let permission: AOMPermission
    public let from: AOMPermissionStatus
    public let to: AOMPermissionStatus

    public var restartMayBeNeeded: Bool {
        switch permission {
        case .screenRecording, .inputMonitoring: true
        default: false
        }
    }
}

public enum AOMPermissionTransitions {
    public static func changed(from old: [AOMPermission: AOMPermissionStatus],
                        to new: [AOMPermission: AOMPermissionStatus]) -> [AOMPermissionChange] {
        AOMPermission.allCases.compactMap { permission in
            guard let before = old[permission], let after = new[permission],
                  before != after else { return nil }
            return AOMPermissionChange(permission: permission, from: before, to: after)
        }
    }
}
