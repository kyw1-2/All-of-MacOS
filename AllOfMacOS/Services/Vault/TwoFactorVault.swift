import AOMCore
import AppKit
import Combine
import LocalAuthentication
import ScreenCaptureKit
import Vision

/// Where the vault keeps secrets (the login keychain; a fake in tests).
protocol TwoFactorSecretStore {
    func read(_ account: String) -> (OSStatus, Data?)
    func set(_ data: Data?, account: String, label: String) -> OSStatus
}

extension AOMKeychain: TwoFactorSecretStore {}

/// 7.28 (DeepSeek roadmap-16 §2.5, Step Two): two-factor codes kept on this
/// Mac. The secrets live in the login keychain (this device only, never in a
/// backup); the file in Application Support holds only names and settings.
/// Codes are shown after Touch ID or the login password, copied marked
/// concealed (clipboard histories skip them) and cleared after 30 seconds.
@MainActor
final class TwoFactorVault: ObservableObject {
    static let shared = TwoFactorVault(screen: .shared)
    nonisolated static let keychain = AOMKeychain(service: "com.kyw.allofmacos.totp")
    /// How long an unlock lasts without the window open.
    static let unlockLifetime: TimeInterval = 300
    static let clipboardSeconds: Double = 30

    struct Account: Codable, Identifiable, Equatable {
        var id: UUID
        var issuer: String
        var name: String
        var algorithm: TOTPAlgorithm
        var digits: Int
        var period: Int
        var added: Date

        /// 9.3.1: never empty; a secret added without a name was a blank row.
        var title: String { !issuer.isEmpty ? issuer : (!name.isEmpty ? name : "Unnamed Account") }
        var subtitle: String { issuer.isEmpty ? "" : name }
    }

    @Published private(set) var accounts: [Account] = []
    @Published private(set) var unlockedUntil: Date?
    @Published var message: String?

    /// 7.35 (P1-01): whether the account list on disk could be read. A list
    /// that exists but can't be read is never written over from an empty one.
    enum StorageState: Equatable { case ok, unreadable(String), setAside }
    @Published private(set) var storageState: StorageState = .ok
    /// What is wrong with the list on disk, in words; said until it is read.
    private var storageNote: String?

    private var secrets: [UUID: Data] = [:]
    /// Accounts whose secret couldn't be read since the unlock. 9.2 (re-review
    /// 04-22): the keychain was asked again every second for each of them.
    private var unreadable: Set<UUID> = []
    /// Each account's code for the period it is good for.
    private var codes: [UUID: (counter: UInt64, code: String)] = [:]
    private let fileURL: URL
    private let keychain: TwoFactorSecretStore
    private let writeFile: (Data, URL) throws -> Void
    private let screen: AOMScreenUse?
    private var screenUse: AnyCancellable?
    private var authorization: UUID?

    init(fileURL: URL? = nil, keychain: TwoFactorSecretStore = TwoFactorVault.keychain,
         screen: AOMScreenUse? = nil,
         writeFile: @escaping (Data, URL) throws -> Void = { try AOMAtomicFileStore.write($0, to: $1) }) {
        self.fileURL = fileURL ?? AOMSupportDirectory.file("TwoFactor/accounts.json")
        self.keychain = keychain
        self.writeFile = writeFile
        self.screen = screen
        load()
        screenUse = screen?.$isInUse.removeDuplicates().sink { [weak self] active in
            MainActor.assumeIsolated { if !active { self?.lock() } }
        }
    }

    var isUnlocked: Bool { authorization != nil && screen?.isInUse != false && (unlockedUntil ?? .distantPast) > Date() }

    // MARK: Storage

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            storageState = .ok
            storageNote = nil
            return
        }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            storageState = .unreadable(error.localizedDescription)
            storageNote = "The two-factor account list couldn't be read, so nothing is saved over it until it can be: \(error.localizedDescription)"
            message = storageNote
            return
        }
        if let decoded = try? Self.decoder().decode([Account].self, from: data) {
            accounts = decoded
            storageState = .ok
            storageNote = nil
        } else if let kept = AOMAtomicFileStore.quarantine(fileURL) {
            // A damaged list is kept under another name; the secrets stay in
            // the keychain. 9.3.1: and the window says so, where it said
            // "No accounts yet".
            storageState = .setAside
            storageNote = "The two-factor account list was damaged. It is kept as \(kept.lastPathComponent), and the secrets are still in your keychain."
            message = storageNote
        } else {
            // 9.3.1: the next account added replaced it.
            let why = "It is damaged and couldn't be moved aside."
            storageState = .unreadable(why)
            storageNote = "The two-factor account list isn't written over: \(why)"
            message = storageNote
        }
    }

    enum StorageError: LocalizedError {
        case unreadable
        var errorDescription: String? { "The account list on this Mac couldn't be read, so it isn't written over." }
    }

    /// 7.35 (P1-01): throws instead of dropping the error; callers undo
    /// their change when it fails.
    private func save() throws {
        if case .unreadable = storageState { throw StorageError.unreadable }
        try writeFile(Self.encoder().encode(accounts), fileURL)
    }

    // MARK: Lock

    private var unlockContext: LAContext?

    /// Touch ID, a watch or the login password. Tests and previews skip it.
    func unlock() async -> Bool {
        guard screen?.isInUse != false, !Task.isCancelled else { return false }
        if isUnlocked { return true }
        if PresetManager.isRunningTests || PresetManager.isUIPreview { didUnlock(); return true }
        guard unlockContext == nil else { return false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = "This Mac can't confirm it's you: \(error?.localizedDescription ?? "no password or Touch ID")."
            return false
        }
        unlockContext = context
        defer { if unlockContext === context { unlockContext = nil } }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "show your two-factor codes")
            guard unlockContext === context, screen?.isInUse != false, !Task.isCancelled else { return false }
            if ok { didUnlock() }
            return ok
        } catch {
            // 9.3.1: only a prompt someone closed has nothing to say.
            if unlockContext === context {
                message = Self.wasDismissed(error) ? storageNote : "AOM couldn't confirm it's you: \(error.localizedDescription)"
            }
            return false
        }
    }

    private func didUnlock() {
        // The list may be readable by now.
        if case .unreadable = storageState { load() }
        message = storageNote
        authorization = UUID()
        unlockedUntil = Date().addingTimeInterval(Self.unlockLifetime)
        scheduleRelock()
    }

    /// Pure: whether the prompt ended because it was closed, by a person, the
    /// system or `lock()`, rather than because something is wrong.
    static func wasDismissed(_ error: Error) -> Bool {
        switch (error as? LAError)?.code {
        case .userCancel?, .userFallback?, .appCancel?, .systemCancel?, .invalidContext?: return true
        default: return false
        }
    }

    func lock() {
        let pending = unlockContext
        unlockContext = nil
        pending?.invalidate()
        authorization = nil
        unlockedUntil = nil
        forgetSecrets()
        relockTask?.cancel(); relockTask = nil
    }

    /// 7.29 (DeepSeek D3): the secrets read while unlocked leave memory when
    /// the unlock ends, even with the window still open.
    private var relockTask: Task<Void, Never>?

    private func scheduleRelock() {
        relockTask?.cancel()
        let lifetime = Self.unlockLifetime
        relockTask = Task { @MainActor [weak self] in
            // 9.3.1: on the clock that goes on while the Mac sleeps, and the
            // end whatever the wall clock says: one set back a little kept the
            // secrets in memory until the next unlock.
            try? await Task.sleep(for: .seconds(lifetime))
            guard !Task.isCancelled else { return }
            self?.expireIfNeeded(now: .distantFuture)
        }
    }

    /// Clears the cached secrets once the unlock has run out.
    func expireIfNeeded(now: Date = Date()) {
        guard let unlockedUntil, unlockedUntil <= now else { return }
        lock()
    }

    private func forgetSecrets() {
        secrets.removeAll()
        unreadable.removeAll()
        codes.removeAll()
    }

    /// Secrets held in memory (tests).
    var cachedSecretCount: Int { secrets.count }

    /// UI previews only (`--aom-preview-file-tool twofactor:sample`): sample
    /// accounts held in memory, never in the keychain or on disk.
    static func previewSample() -> TwoFactorVault {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-2fa-preview-\(UUID().uuidString)", isDirectory: true)
        let vault = TwoFactorVault(fileURL: folder.appendingPathComponent("accounts.json"))
        guard PresetManager.isUIPreview || PresetManager.isRunningTests else { return vault }
        let samples: [(String, String, String)] = [("GitHub", "kyw@example.com", "JBSWY3DPEHPK3PXP"),
                                                   ("Google", "kyw@example.com", "GEZDGNBVGY3TQOJQ"),
                                                   ("Apple Developer", "Team 7X2K", "MFRGGZDFMZTWQ2LK"),
                                                   ("토스", "010-****-1234", "KRSXG5CTMVRXEZLU")]
        for (issuer, name, secret) in samples {
            let account = Account(id: UUID(), issuer: issuer, name: name, algorithm: .sha1, digits: 6, period: 30, added: Date())
            vault.accounts.append(account)
            vault.secrets[account.id] = TOTP.base32Decode(secret)
        }
        vault.accounts.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        vault.authorization = UUID()
        vault.unlockedUntil = Date().addingTimeInterval(unlockLifetime)
        return vault
    }

    // MARK: Codes

    private func secret(for account: Account) -> Data? {
        if let cached = secrets[account.id] { return cached }
        guard !unreadable.contains(account.id) else { return nil }
        let (status, data) = keychain.read(account.id.uuidString)
        guard status == errSecSuccess, let data else {
            unreadable.insert(account.id)
            return nil
        }
        secrets[account.id] = data
        return data
    }

    /// The current code, or nil while locked or when the keychain item is gone.
    func code(for account: Account, at date: Date = Date()) -> String? {
        guard isUnlocked else {
            // Asked while the window is drawn: the secrets go at once, and
            // the window hears of it once it is.
            forgetSecrets()
            if unlockedUntil != nil { Task { @MainActor [weak self] in self?.expireIfNeeded() } }
            return nil
        }
        // A stale launcher row or a removed account must not read an orphaned
        // keychain item or return its still-cached code.
        guard let account = accounts.first(where: { $0.id == account.id }) else { return nil }
        let counter = TOTP.counter(at: date, period: account.period)
        if let known = codes[account.id], known.counter == counter { return known.code }
        guard let secret = secret(for: account) else { return nil }
        let code = TOTP.hotp(secret: secret, counter: counter, digits: account.digits, algorithm: account.algorithm)
        codes[account.id] = (counter, code)
        return code
    }

    /// Copies the code concealed and transient; cleared after 30 s if
    /// nothing else was copied since.
    @discardableResult
    func copy(_ account: Account) -> Bool {
        // A click asks the keychain once more.
        unreadable.remove(account.id)
        guard let code = code(for: account) else {
            // 9.3.1: the window said "Copied", and the launcher nothing.
            if isUnlocked {
                GestureHUD.shared.show(title: "No code to copy", detail: "\(account.title): its secret couldn't be read from the keychain",
                                       icon: "lock.shield", kind: .failure)
            }
            return false
        }
        ClipboardMCPSettings.copyPrivately(code, seconds: Self.clipboardSeconds)
        GestureHUD.shared.show(title: "Code copied", detail: "\(account.title) · cleared in 30 s", icon: "lock.shield")
        return true
    }

    // MARK: Adding and removing

    enum AddError: LocalizedError, Equatable {
        case locked, notALink, duplicate, needsName, keychain(OSStatus), storage(String)
        var errorDescription: String? {
            switch self {
            case .locked: return "Unlock the two-factor vault before changing accounts."
            case .notALink: return "That isn't an otpauth://totp link or a base32 secret."
            case .duplicate: return "That account is already in the list."
            case .needsName: return "One account without a name is in the list already. Type a name for this one."
            case .keychain(let status): return "The keychain refused the secret (\(status))."
            case .storage(let why): return "The account wasn't saved: \(why) Nothing was added."
            }
        }
    }

    /// Adds an `otpauth://` link, or a bare base32 secret with a name.
    @discardableResult
    func add(link: String, fallbackName: String = "") throws -> Account {
        guard isUnlocked else { throw AddError.locked }
        var parsed: TOTP.Parsed
        if let link = TOTP.parse(link) {
            parsed = link
            // 9.3.1: a name typed beside a link that names no service was dropped.
            if parsed.issuer.isEmpty { parsed.issuer = fallbackName }
        } else if let secret = TOTP.base32Decode(link.trimmingCharacters(in: .whitespacesAndNewlines)), secret.count >= 10 {
            parsed = TOTP.Parsed(issuer: fallbackName, account: "", secret: secret, algorithm: .sha1,
                                 digits: TOTP.defaultDigits, period: TOTP.defaultPeriod)
        } else {
            throw AddError.notALink
        }
        if accounts.contains(where: { $0.issuer == parsed.issuer && $0.name == parsed.account }) {
            throw parsed.issuer.isEmpty && parsed.account.isEmpty ? AddError.needsName : AddError.duplicate
        }
        let account = Account(id: UUID(), issuer: parsed.issuer, name: parsed.account, algorithm: parsed.algorithm,
                              digits: parsed.digits, period: parsed.period, added: Date())
        if case .unreadable(let why) = storageState { throw AddError.storage(why) }
        let status = keychain.set(parsed.secret, account: account.id.uuidString,
                                  label: "All of MacOS 2FA: \(account.title)")
        guard status == errSecSuccess else { throw AddError.keychain(status) }
        accounts.append(account)
        accounts.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        secrets[account.id] = parsed.secret
        do {
            try save()
        } catch {
            // 7.35 (P1-01): the list didn't keep it, so neither does the keychain.
            accounts.removeAll { $0.id == account.id }
            secrets[account.id] = nil
            _ = keychain.set(nil, account: account.id.uuidString, label: "")
            throw AddError.storage(error.localizedDescription)
        }
        return account
    }

    /// 7.35 (P1-01): the list is saved first; only then does the secret
    /// leave the keychain. A list that can't be saved keeps the account.
    @discardableResult
    func remove(_ account: Account) -> Bool {
        guard isUnlocked else { message = AddError.locked.localizedDescription; return false }
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return false }
        let removed = accounts.remove(at: index)
        do { try save() } catch {
            accounts.insert(removed, at: index)
            message = "\(account.title) wasn't removed: \(error.localizedDescription)"
            return false
        }
        secrets[account.id] = nil
        codes[account.id] = nil
        unreadable.remove(account.id)
        let status = keychain.set(nil, account: account.id.uuidString, label: "")
        if status != errSecSuccess {
            message = "\(account.title) was removed; its secret couldn't be deleted from the keychain (\(status))."
        }
        return true
    }

    /// Reads every QR code on the display under the pointer (AOM's own
    /// windows left out) and adds the otpauth links among them.
    func scanScreen() async -> String {
        let admitted = authorization
        return await scanScreen(readPayloads: {
            let capture = try await ScreenCaptureService.shared.captureDisplayUnderPointerWithoutAOM()
            try Task.checkCancellation()
            guard self.isUnlocked, self.authorization == admitted else { throw CancellationError() }
            guard CGPreflightScreenCaptureAccess() else { throw CocoaError(.fileReadNoPermission) }
            let codes = try await TextRecognitionEngine.detectBarcodes(capture.image, symbologies: [.qr])
            guard CGPreflightScreenCaptureAccess() else { throw CocoaError(.fileReadNoPermission) }
            return codes.map(\.payload)
        })
    }

    /// The unlock that initiated an asynchronous scan is the only one allowed
    /// to commit it. A subsequent unlock is not authorization for old pixels.
    func scanScreen(readPayloads: () async throws -> [String]) async -> String {
        guard isUnlocked, let ticket = authorization, !Task.isCancelled else { return "Unlock the vault before scanning." }
        do {
            let codes = try await readPayloads()
            guard isUnlocked, authorization == ticket, !Task.isCancelled else { return "Scan ended. Nothing was added." }
            let links = codes.filter { $0.lowercased().hasPrefix("otpauth://totp") }
            guard !links.isEmpty else {
                return codes.isEmpty ? "No QR code on this screen." : "The QR code on screen isn't a two-factor link."
            }
            var added: [String] = []
            var failures: [String] = []
            for link in links {
                guard isUnlocked, authorization == ticket, !Task.isCancelled else {
                    failures.append("The scan ended before this account was added.")
                    break
                }
                do { added.append(try add(link: link).title) } catch { failures.append(error.localizedDescription) }
            }
            return Self.scanSummary(added: added, failures: failures)
        } catch {
            guard isUnlocked, authorization == ticket, !Task.isCancelled else { return "Scan ended. Nothing was added." }
            return "The screen couldn't be read: \(error.localizedDescription) Screen Recording permission is needed."
        }
    }

    /// Pure: what a scan did. 9.3.1: with one of two codes added, nothing was
    /// said of the other.
    static func scanSummary(added: [String], failures: [String]) -> String {
        guard !added.isEmpty else { return failures.first ?? "Nothing was added." }
        let done = "Added " + added.joined(separator: ", ") + "."
        return failures.first.map { "\(done) \(failures.count) not added: \($0)" } ?? done
    }
}
