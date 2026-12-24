import AOMCore
import Foundation

/// Match wire bytes, not Swift's canonically equivalent Unicode strings.
/// A display name, start folder and link preferences aren't credentials.
struct RemoteCredentialScope: Equatable {
    private let fields: [Data]
    let needsSecret: Bool

    init(_ value: RemoteConnection) {
        var identity = [value.kind.rawValue, value.address]
        switch value.kind {
        case .webdav:
            identity.append(value.user)
            needsSecret = !value.user.isEmpty
        case .s3:
            identity += [value.user, value.bucket, value.region]
            needsSecret = true
        case .sftp:
            identity.append(String(value.port))
            needsSecret = false
        }
        fields = identity.map { Data($0.utf8) }
    }
}

/// No secret in the receipt or preferences. A new server gets a fresh ID:
/// in-flight operations and automatic uploads must never inherit its key.
struct RemoteProfileStore {
    var read: () -> Data?
    var write: (Data?) -> Void
    var upload: () -> String
    var selectUpload: (String) -> Void
    var setSecret: (RemoteConnection, String?) -> Bool

    struct Receipt {
        let profiles: [RemoteConnection]
        let saved: RemoteConnection?
        let uploadDisabled: Bool
    }

    enum Failure: String, LocalizedError {
        case stale = "Connections changed. Close this editor and review the list again."
        case missing = "Enter the password or secret key for this connection."
        case credentials = "Keychain couldn’t save the change. Check access and try again."
        case storage = "Couldn’t save the connection settings. Check access and try again."
        case rollback = "Couldn’t restore all settings. Check Connections and Keychain before retrying."
        var errorDescription: String? { rawValue }
    }

    /// Keychain and preferences cannot commit together. Verify preference
    /// readback and retire the original credential only as the last step.
    func commit(_ profiles: [RemoteConnection], original: RemoteConnection?,
                draft: RemoteConnection?, secret: String = "") throws -> Receipt {
        let previous = read()
        let stored = previous.flatMap { try? JSONDecoder().decode([RemoteConnection].self, from: $0) }
        guard (previous == nil && profiles.isEmpty) || (stored == profiles &&
              stored?.map(RemoteCredentialScope.init) == profiles.map(RemoteCredentialScope.init)),
              Set(profiles.map(\.id)).count == profiles.count else { throw Failure.stale }

        var next = profiles
        var saved = draft
        var retired: RemoteConnection?
        if let original {
            guard let index = profiles.firstIndex(of: original),
                  RemoteCredentialScope(profiles[index]) == RemoteCredentialScope(original),
                  draft == nil || draft?.id == original.id else { throw Failure.stale }
            if var replacement = draft {
                if RemoteCredentialScope(original) != RemoteCredentialScope(replacement) {
                    replacement.id = UUID()
                    retired = original
                }
                saved = replacement
                next[index] = replacement
            } else {
                next.remove(at: index)
                retired = original
            }
        } else if let draft, !profiles.contains(where: { $0.id == draft.id }) {
            next.append(draft)
        } else { throw Failure.stale }

        if let saved {
            try RemoteClients.validate(saved)
            if RemoteCredentialScope(saved).needsSecret, original?.id != saved.id, secret.isEmpty {
                throw Failure.missing
            }
        }
        let encoded = try JSONEncoder().encode(next)
        let replacement = saved.flatMap { RemoteCredentialScope($0).needsSecret && !secret.isEmpty ? $0 : nil }
        var staged: RemoteConnection?
        var disabled: String?
        do {
            if let replacement, replacement.id != original?.id {
                guard setSecret(replacement, secret) else { throw Failure.credentials }
                staged = replacement
            }
            guard read() == previous else { throw Failure.stale }
            // A folder/link edit keeps its credential ID. Turn off its old
            // automatic destination before publishing that ID with a new scope.
            if let original, saved.map(RemoteUploadScope.init) != RemoteUploadScope(original),
               upload() == original.id.uuidString {
                disabled = original.id.uuidString
                selectUpload("")
                guard upload().isEmpty else { throw Failure.storage }
            }
            guard read() == previous else { throw Failure.stale }
            write(encoded)
            guard read() == encoded else { throw Failure.storage }
            if let retired {
                guard setSecret(retired, nil) else { throw Failure.credentials }
            } else if let replacement, staged == nil {
                guard setSecret(replacement, secret) else { throw Failure.credentials }
            }
        } catch {
            // Never undo another editor's write or a different upload selection.
            if read() == encoded { write(previous) }
            if let disabled, upload().isEmpty, read() == previous { selectUpload(disabled) }
            let cleaned = staged.map { setSecret($0, nil) } ?? true
            guard cleaned, read() == previous, disabled == nil || upload() == disabled else {
                throw Failure.rollback
            }
            throw error
        }
        return Receipt(profiles: next, saved: saved, uploadDisabled: disabled != nil)
    }
}
