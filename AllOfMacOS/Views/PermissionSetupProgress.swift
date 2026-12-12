import AOMCore
import Foundation

/// One definition of setup progress shared by onboarding and Settings.
/// A missing answer is not a denial, nor can it certify that setup finished.
struct PermissionSetupProgress {
    enum Scope { case core, welcomeExpanded, settingsExpanded }

    let required: [AOMPermission]
    let allowed: [AOMPermission]
    let unresolved: [AOMPermission]
    let isChecking: Bool

    init(required: [AOMPermission], statuses: [AOMPermission: AOMPermissionStatus]) {
        self.required = required
        allowed = required.filter { statuses[$0] == .granted }
        unresolved = required.filter { statuses[$0] != .granted }
        isChecking = required.isEmpty || required.contains { statuses[$0] == nil }
    }

    var complete: Bool { !isChecking && unresolved.isEmpty }

    var summary: String {
        isChecking ? "Checking permissions…" : "\(allowed.count) of \(required.count) allowed"
    }

    var nextStep: String {
        if isChecking { return "Some features need access in System Settings." }
        if complete { return "All required permissions are allowed." }
        let names = unresolved.map(\.title).joined(separator: ", ")
        return "Review later in Settings › Permissions: \(names)."
    }

    /// Opening the welcome screen must not trigger file probes for Full
    /// Disk Access. Optional checks run only inside an expanded disclosure.
    static func read(required: [AOMPermission], optional: [AOMPermission], scope: Scope,
                     status: (AOMPermission) -> AOMPermissionStatus) -> [AOMPermission: AOMPermissionStatus] {
        var answer: [AOMPermission: AOMPermissionStatus] = [:]
        for item in required { answer[item] = status(item) }
        if scope != .core {
            for item in optional where answer[item] == nil {
                answer[item] = scope == .welcomeExpanded && item == .fullDiskAccess ? .manualReview : status(item)
            }
        }
        return answer
    }

    static func check(_ scope: Scope) -> [AOMPermission: AOMPermissionStatus] {
        read(required: AOMPermission.required, optional: AOMPermission.optional, scope: scope) { permission in
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("--aom-preview-access-partial") {
                    switch permission {
                    case .accessibility, .screenRecording: return .granted
                    case .inputMonitoring: return .denied
                    case .microphone: return .notDetermined
                    default: return .manualReview
                    }
                }
                if args.contains("--aom-preview-access-ready") {
                    return permission.essential ? .granted : .manualReview
                }
            }
#endif
            return permission.status
        }
    }
}
