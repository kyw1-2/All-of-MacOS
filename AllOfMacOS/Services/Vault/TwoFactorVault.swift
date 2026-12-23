import AOMCore
import AppKit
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
    static let shared = TwoFactorVault()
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

        var title: String { issuer.isEmpty ? name : issuer }
        var subtitle: String { issuer.isEmpty ? "" : name }
    }

    @Published private(set) var accounts: [Account] = []
    @Published private(set) var unlockedUntil: Date?
    @Published var message: String?

    /// 7.35 (P1-01): whether the account list on disk could be read. A list
    /// that exists but can't be read is never written over from an empty one.
    enum StorageState: Equatable { case ok, unreadable(String), setAside }
    @Published private(set) var storageState: StorageState = .ok

    private var secrets: [UUID: Data] = [:]
    /// Accounts whose secret couldn't be read since the unlock. 9.2 (re-review
    /// 04-22): the keychain was asked again every second for each of them.
    private var unreadable: Set<UUID> = []
    /// Each account's code for the period it is good for.
    private var codes: [UUID: (counter: UInt64, code: String)] = [:]
    private let fileURL: URL
    private let keychain: TwoFactorSecretStore
    private let writeFile: (Data, URL) throws -> Void

    init(fileURL: URL? = nil, keychain: TwoFactorSecretStore = TwoFactorVault.keychain,
         writeFile: @escaping (Data, URL) throws -> Void = { try AOMAtomicFileStore.write($0, to: $1) }) {
        self.fileURL = fileURL ?? AOMSupportDirectory.file("TwoFactor/accounts.json")
        self.keychain = keychain
        self.writeFile = writeFile
        load()
    }

    var isUnlocked: Bool { (unlockedUntil ?? .distantPast) > Date() }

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
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            storageState = .unreadable(error.localizedDescription)
            message = "The two-factor account list couldn't be read, so nothing is saved over it until it can be: \(error.localizedDescription)"
            return
        }
        if let decoded = try? Self.decoder().decode([Account].self, from: data) {
            accounts = decoded
        } else {
            // A damaged list is kept under another name; the secrets stay in
            // the keychain.
            _ = AOMAtomicFileStore.quarantine(fileURL)
            storageState = .setAside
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
        if isUnlocked { return true }
        if PresetManager.isRunningTests || PresetManager.isUIPreview { unlockedUntil = Date().addingTimeInterval(Self.unlockLifetime); scheduleRelock(); return true }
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
            guard unlockContext === context, !Task.isCancelled else { return false }
            if ok { unlockedUntil = Date().addingTimeInterval(Self.unlockLifetime); scheduleRelock() }
            return ok
        } catch {
            if unlockContext === context { message = nil }
            return false
        }
    }

    func lock() {
        let pending = unlockContext
        unlockContext = nil
        pending?.invalidate()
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
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.expireIfNeeded()
        }
    }

    /// Clears the cached secrets once the unlock has run out.
    func expireIfNeeded(now: Date = Date()) {
        guard (unlockedUntil ?? .distantPast) <= now else { return }
        unlockedUntil = nil
        forgetSecrets()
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
        guard isUnlocked else { expireIfNeeded(); return nil }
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
        guard let code = code(for: account) else { return false }
        ClipboardMCPSettings.copyPrivately(code, seconds: Self.clipboardSeconds)
        GestureHUD.shared.show(title: "Code copied", detail: "\(account.title) · cleared in 30 s", icon: "lock.shield")
        return true
    }

    // MARK: Adding and removing

    enum AddError: LocalizedError, Equatable {
        case notALink, duplicate, keychain(OSStatus), storage(String)
        var errorDescription: String? {
            switch self {
            case .notALink: return "That isn't an otpauth://totp link or a base32 secret."
            case .duplicate: return "That account is already in the list."
            case .keychain(let status): return "The keychain refused the secret (\(status))."
            case .storage(let why): return "The account wasn't saved: \(why) Nothing was added."
            }
        }
    }

    /// Adds an `otpauth://` link, or a bare base32 secret with a name.
    @discardableResult
    func add(link: String, fallbackName: String = "") throws -> Account {
        let parsed: TOTP.Parsed
        if let link = TOTP.parse(link) {
            parsed = link
        } else if let secret = TOTP.base32Decode(link.trimmingCharacters(in: .whitespacesAndNewlines)), secret.count >= 10 {
            parsed = TOTP.Parsed(issuer: fallbackName, account: "", secret: secret, algorithm: .sha1,
                                 digits: TOTP.defaultDigits, period: TOTP.defaultPeriod)
        } else {
            throw AddError.notALink
        }
        if accounts.contains(where: { $0.issuer == parsed.issuer && $0.name == parsed.account }) { throw AddError.duplicate }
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
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return false }
        let removed = accounts.remove(at: index)
        do { try save() } catch {
            accounts.insert(removed, at: index)
            message = "\(account.title) wasn't removed: \(error.localizedDescription)"
            return false
        }
        secrets[account.id] = nil
        let status = keychain.set(nil, account: account.id.uuidString, label: "")
        if status != errSecSuccess {
            message = "\(account.title) was removed; its secret couldn't be deleted from the keychain (\(status))."
        }
        return true
    }

    /// Reads every QR code on the display under the pointer (AOM's own
    /// windows left out) and adds the otpauth links among them.
    func scanScreen() async -> String {
        do {
            let capture = try await ScreenCaptureService.shared.captureDisplayUnderPointerWithoutAOM()
            let codes = try await TextRecognitionEngine.detectBarcodes(capture.image, symbologies: [.qr])
            let links = codes.map(\.payload).filter { $0.lowercased().hasPrefix("otpauth://totp") }
            guard !links.isEmpty else {
                return codes.isEmpty ? "No QR code on this screen." : "The QR code on screen isn't a two-factor link."
            }
            var added: [String] = []
            var failures: [String] = []
            for link in links {
                do { added.append(try add(link: link).title) } catch { failures.append(error.localizedDescription) }
            }
            if !added.isEmpty { return "Added " + added.joined(separator: ", ") + "." }
            return failures.first ?? "Nothing was added."
        } catch {
            return "The screen couldn't be read: \(error.localizedDescription) Screen Recording permission is needed."
        }
    }
}
