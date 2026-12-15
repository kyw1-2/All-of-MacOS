import AOMCore
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// One history target per open editor. A successful encode or a scheduled save
/// is not a save receipt: wait for the index write and recheck the revision.
@MainActor
final class ClipboardImageEdit {
    enum Failure: Error, Equatable {
        case changed, unavailable, tooLarge, encoding, timedOut, unconfirmed, busy

        var message: String {
            switch self {
            case .changed: return "Could not update history. The original changed or expired. Use Save As."
            case .unavailable: return "Could not access clipboard history. Try again or use Save As."
            case .tooLarge: return "Image too large for clipboard history. Use Save As."
            case .encoding: return "Could not create the image. Try again or use Save As."
            case .timedOut: return "Could not update history in time. Try again or use Save As."
            case .unconfirmed: return "Could not confirm the history update. Retry or use Save As."
            case .busy: return "Could not start another update while saving."
            }
        }
    }
    typealias Outcome = Result<UUID, Failure>
    typealias Encoder = (CGImage, @escaping @MainActor (Data?) -> Void) -> Void
    typealias Confirmation = (UUID, @escaping @MainActor (Bool) -> Void) -> Void
    typealias Timer = (@escaping @MainActor () -> Void) -> Void
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.clipboard-image-edit", qos: .userInitiated)
    private let encode: Encoder
    private let commit: (UUID, Data) -> Outcome
    private let confirm: Confirmation
    private let schedule: Timer
    private let now: () -> TimeInterval
    private var expectedVersion: UUID
    private struct Request {
        let id = UUID()
        let deadline: TimeInterval
        let reply: (Outcome) -> Void
        var staged = false
    }
    private var pending: Request?

    convenience init(entryID: UUID, expectedVersion: UUID, store: ClipboardStore) {
        self.init(expectedVersion: expectedVersion, encode: { image, reply in
            Self.queue.async {
                let png: Data? = autoreleasepool {
                    let bytes = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
                    CGImageDestinationAddImage(destination, image, nil)
                    return CGImageDestinationFinalize(destination) ? bytes as Data : nil
                }
                DispatchQueue.main.async { reply(png) }
            }
        }, commit: { [weak store] version, data in
            store?.editImage(entryID: entryID, expectedVersion: version, png: data) ?? .failure(.unavailable)
        }, confirm: { [weak store] version, reply in
            Task { @MainActor in
                let saved = await store?.confirmEditedImage(entryID: entryID, version: version)
                reply(saved == true)
            }
        }, schedule: { fire in
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { fire() }
        }, now: { ProcessInfo.processInfo.systemUptime })
    }

    init(expectedVersion: UUID, encode: @escaping Encoder, commit: @escaping (UUID, Data) -> Outcome,
         confirm: @escaping Confirmation, schedule: @escaping Timer, now: @escaping () -> TimeInterval) {
        self.expectedVersion = expectedVersion
        self.encode = encode
        self.commit = commit
        self.confirm = confirm
        self.schedule = schedule
        self.now = now
    }

    func apply(_ image: CGImage, reply: @escaping (Outcome) -> Void) {
        guard pending == nil else { reply(.failure(.busy)); return }
        let request = Request(deadline: now() + 15, reply: reply)
        let id = request.id
        pending = request
        schedule { [weak self] in self?.expire(id) }
        encode(image) { [weak self] data in
            guard let self, let current = self.pending, current.id == id, !current.staged else { return }
            guard self.now() < current.deadline else { self.expire(id); return }
            guard let data, !data.isEmpty else { self.finish(id, .failure(.encoding)); return }
            switch self.commit(self.expectedVersion, data) {
            case .failure(let error):
                self.finish(id, .failure(error))
            case .success(let version):
                // Retrying our own unconfirmed write is safe only while its
                // revision is current. Never roll back another editor's change.
                self.expectedVersion = version
                self.pending?.staged = true
                self.confirm(version) { [weak self] saved in
                    guard let self, let active = self.pending, active.id == id else { return }
                    guard self.now() < active.deadline else { self.expire(id); return }
                    self.finish(id, saved ? .success(version) : .failure(.unconfirmed))
                }
            }
        }
    }

    func cancel() { pending = nil }

    private func expire(_ id: UUID) {
        finish(id, .failure(pending?.staged == true ? .unconfirmed : .timedOut))
    }

    private func finish(_ id: UUID, _ outcome: Outcome) {
        guard let request = pending, request.id == id else { return }
        pending = nil
        request.reply(outcome)
    }

    static func replacement(for entry: ClipboardEntry, version: UUID, png: Data, at now: Date) -> Result<ClipboardEntry, Failure> {
        guard entry.kind == .image, !entry.hasExpired(at: now), entry.contentVersion == version else { return .failure(.changed) }
        guard !png.isEmpty else { return .failure(.encoding) }
        guard png.count <= ClipboardStore.maximumEntryBytes else { return .failure(.tooLarge) }
        var updated = entry
        updated.contentRevision = UUID()
        updated.items = [[NSPasteboard.PasteboardType.png.rawValue: png]]
        updated.text = nil
        updated.recognizedText = nil
        updated.recognizedLines = nil
        updated.recognizedImageDigest = nil
        return .success(updated)
    }
}
