import Foundation

/// 7.40.2: one answer to "is what I copy being saved?" for Workspace's
/// Clipboard tile and the menu bar panel. Both looked only at Clipboard's own
/// pause, so they said "Saving history" while AOM was paused (collection
/// stops then) and while the Keychain was locked (copies stay in memory and
/// are not written).
enum ClipboardSavingStatus: Equatable {
    case pausedWithAOM
    case paused(resumesSoon: Bool)
    /// Copies are kept in memory only until the Keychain opens.
    case locked
    /// The archive can't be read; nothing is written until it is recovered.
    case unreadable
    case loading
    case saving

    static func resolve(engineOn: Bool, paused: Bool, resumesSoon: Bool, loading: Bool,
                        storage: ClipboardStore.StorageStatus) -> ClipboardSavingStatus {
        if !engineOn { return .pausedWithAOM }
        switch storage {
        case .transientFailure: return .locked
        case .unreadableArchive: return .unreadable
        case .ok: break
        }
        if paused { return .paused(resumesSoon: resumesSoon) }
        return loading ? .loading : .saving
    }

    @MainActor
    static func current(engineOn: Bool) -> ClipboardSavingStatus {
        let store = ClipboardStore.shared
        return resolve(engineOn: engineOn, paused: store.paused, resumesSoon: store.pauseRemainingSeconds > 0,
                       loading: store.isLoading, storage: store.storageStatus)
    }

    /// Only this state saves what is copied.
    var isSaving: Bool { self == .saving }

    /// Workspace's tile line.
    var tileStatus: String {
        switch self {
        case .pausedWithAOM: return "Paused with AOM"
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
        case .pausedWithAOM, .paused, .loading: return .neutral
        }
    }
}
