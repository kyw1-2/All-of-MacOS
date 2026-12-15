import Foundation

/// 7.40.2: one answer to "is what I copy being saved?" for Workspace's
/// Clipboard tile and the menu bar panel. Both looked only at Clipboard's own
/// pause, so they said "Saving history" while AOM was paused (collection
/// stops then) and while the Keychain was locked (copies stay in memory and
/// are not written).
enum ClipboardSavingStatus: Equatable {
    case pausedWithAOM
    /// 7.53.7 (A01): Clipboard History is turned off in its settings —
    /// nothing is collected, whatever the pause says. Only Settings turns it on.
    case historyOff
    case paused(resumesSoon: Bool)
    /// Copies are kept in memory only until the Keychain opens.
    case locked
    /// The archive can't be read; nothing is written until it is recovered.
    case unreadable
    case loading
    case saving

    static func resolve(engineOn: Bool, enabled: Bool = true, paused: Bool, resumesSoon: Bool, loading: Bool,
                        storage: ClipboardStore.StorageStatus) -> ClipboardSavingStatus {
        if !engineOn { return .pausedWithAOM }
        if !enabled { return .historyOff }
        switch storage {
        case .transientFailure: return .locked
        case .unreadableArchive: return .unreadable
        case .ok: break
        }
        if paused { return .paused(resumesSoon: resumesSoon) }
        return loading ? .loading : .saving
    }

    /// Only this state saves what is copied.
    var isSaving: Bool { self == .saving }

    /// Workspace's tile line.
    var tileStatus: String {
        switch self {
        case .pausedWithAOM: return "Paused with AOM"
        case .historyOff: return "History off"
        case .paused(let soon): return soon ? "Paused, resumes soon" : "Paused"
        case .locked: return "Locked, Try Again"
        case .unreadable: return "Not saving, history can't be read"
        case .loading: return "Unlocking history"
        case .saving: return "Saving history"
        }
    }

    /// The tone a problem is shown in (nil while saving).
    var tone: AOMTone? {
        switch self {
        case .saving: return nil
        case .locked, .unreadable: return .warning
        case .pausedWithAOM, .historyOff, .paused, .loading: return .neutral
        }
    }
}

/// Temporary pause is separate from disabling history in Settings. Pausing
/// in-memory collection is still possible if writing the archive is blocked.
struct ClipboardLibrarySaving {
    let status: ClipboardSavingStatus
    let canPause: Bool
    let canResume: Bool

    init(engineOn: Bool, enabled: Bool, paused: Bool, resumesSoon: Bool, loading: Bool,
         storage: ClipboardStore.StorageStatus) {
        status = ClipboardSavingStatus.resolve(engineOn: engineOn, enabled: enabled, paused: paused,
                                              resumesSoon: resumesSoon, loading: loading, storage: storage)
        canPause = engineOn && enabled && !paused
        canResume = engineOn && enabled && paused && !loading && storage == .ok
    }
}
