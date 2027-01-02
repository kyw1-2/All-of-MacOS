import AOMCore
import AppKit
import Combine

/// One user-authorized screen reading, possibly multiple attachments. A
/// lock, sleep or session switch retires the old reading even if the screen
/// becomes usable again while OCR is suspended.
struct AOMScreenAttachmentAdmission {
    private(set) var retired = false
    mutating func observe(screenInUse: Bool) { if !screenInUse { retired = true } }
    func allows(screenInUse: Bool, locked: Bool, permission: Bool, cancelled: Bool) -> Bool {
        !retired && screenInUse && !locked && permission && !cancelled
    }
}

@MainActor
final class AOMScreenAttachmentSession {
    private var admission = AOMScreenAttachmentAdmission()
    private var activity: AnyCancellable?
    init() {
        activity = AOMScreenUse.shared.$isInUse.sink { [weak self] active in
            self?.admission.observe(screenInUse: active)
        }
    }
    var allowsRead: Bool {
        admission.allows(screenInUse: AOMScreenUse.shared.isInUse, locked: ScreenLock.isLocked,
                         permission: ScreenCaptureService.hasPermission, cancelled: Task.isCancelled)
    }
}

/// Text that goes with one question (7.4): the clipboard (@clip), the
/// window the launcher opened over (@window) or the display under the
/// pointer (@screen). Screen text is read with on-device OCR; only the text
/// goes to the model, and text that looks like a password or key is held
/// back as the clipboard's is.
struct AOMAIAttachment: Equatable {
    /// "Clipboard", "Safari window", "Screen".
    let label: String
    /// How the text is introduced to the model.
    let heading: String
    let text: String

    static let limit = 20_000

    var sent: String { "\n\n\(heading):\n```\n\(text)\n```" }

    static func clipboard(_ text: String) -> AOMAIAttachment {
        AOMAIAttachment(label: "Clipboard", heading: "Clipboard text the user attached", text: text)
    }

    /// Pure: OCR text to an attachment, or why it isn't attached.
    static func screenText(_ text: String, label: String, heading: String) -> Result<AOMAIAttachment, AOMAIError> {
        // Descriptive metadata leaves the Mac too, even when the OCR text is
        // innocuous. Never put a detected secret into a receipt or heading.
        guard !ClipboardSecretScanner.containsAISecret(inText: label),
              !ClipboardSecretScanner.containsAISecret(inText: heading) else {
            return .failure(AOMAIError(message: "The screen attachment metadata looks like a password or key, so it wasn't attached."))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(AOMAIError(message: "No text found in the \(label.lowercased()), so nothing was attached.")) }
        if ClipboardSecretScanner.containsAISecret(inText: trimmed) {
            return .failure(AOMAIError(message: "The \(label.lowercased()) shows what looks like a password or key, so it wasn't attached."))
        }
        return .success(AOMAIAttachment(label: label, heading: heading, text: String(trimmed.prefix(limit))))
    }

    /// Reads @screen or @window now.
    @MainActor
    static func capture(_ source: AOMAIRecordSource, frontApp: NSRunningApplication?,
                        session: AOMScreenAttachmentSession) async -> Result<AOMAIAttachment, AOMAIError> {
        guard ScreenCaptureService.hasPermission else {
            return .failure(AOMAIError(message: "\(source.mention) needs Screen Recording for AOM (System Settings › Privacy & Security)."))
        }
        let changed = AOMAIError(message: "The screen or app session changed during reading. Attach it again when ready.")
        guard session.allowsRead else { return .failure(changed) }
        let service = ScreenCaptureService.shared
        do {
            switch source {
            case .window:
                guard let app = frontApp, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    return .failure(AOMAIError(message: "@window reads the app the launcher opened over; open the launcher from that app."))
                }
                func stillSameApp() -> Bool {
                    !app.isTerminated && NSRunningApplication(processIdentifier: app.processIdentifier)?.isEqual(app) == true
                }
                guard stillSameApp() else { return .failure(changed) }
                let window = try await service.frontWindow(of: app.processIdentifier)
                guard session.allowsRead, stillSameApp(), window.owningApplication?.processID == app.processIdentifier else { return .failure(changed) }
                let result = try await service.captureWindow(window)
                guard session.allowsRead, stillSameApp() else { return .failure(changed) }
                let name = app.localizedName ?? "App"
                let text = await ClipboardImageText.recognize(result.image, maximumLength: limit)?.text ?? ""
                guard session.allowsRead, stillSameApp() else { return .failure(changed) }
                // The title says what the text is from; one that looks like a key stays here.
                let title = window.title ?? ""
                let named = title.isEmpty || ClipboardSecretScanner.containsAISecret(inText: title) ? name : "\(name) — \(title)"
                return screenText(text, label: "\(name) window", heading: "Text read from the user's \(named) window (OCR)")
            case .screen:
                let result = try await service.captureScreenAttachmentWithoutAOM()
                guard session.allowsRead else { return .failure(changed) }
                let text = await ClipboardImageText.recognize(result.image, maximumLength: limit)?.text ?? ""
                guard session.allowsRead else { return .failure(changed) }
                return screenText(text, label: "Screen", heading: "Text read from the user's screen (OCR)")
            default:
                return .failure(AOMAIError(message: "\(source.mention) isn't read from the screen."))
            }
        } catch {
            return .failure(AOMAIError(message: "\(source.mention) couldn't be read: \(error.localizedDescription)"))
        }
    }
}
