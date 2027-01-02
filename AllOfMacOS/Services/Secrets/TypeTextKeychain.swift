import AOMCore
import AppKit
import LocalAuthentication
import SwiftUI

/// 8.18 (spec U05): Touch ID, or the login password, before a Keychain item
/// is typed.
enum TypeTextAuth {
    static func confirm(reason: String, completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}

/// 8.18 (spec U05, "옮기는 순서"): moves a Type Text step's typed value into
/// the login Keychain. In order: store the Keychain item, point the step at
/// it, clear the old text (the preset saves without it), then remove the
/// copies left in preset backups. Nothing is logged with the value.
@MainActor
enum TypeTextKeychainMigration {
    struct Outcome: Equatable {
        var backupsCleaned: Int
        var backupsFailed: Int
        /// Couldn't be read, so nobody knows (9.6.2).
        var backupsUnread = 0
    }

    /// A free name like "Password", "Password 2".
    static func suggestedName(for trigger: Trigger) -> String {
        let base = trigger.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Type Text" : trigger.name
        let taken = Set(TypeTextSecrets.names())
        var name = String(base.prefix(50))
        var counter = 2
        while taken.contains(name) { name = "\(base.prefix(46)) \(counter)"; counter += 1 }
        return name
    }

    /// Stores `value` under `name`; the caller then saves the step with
    /// `keychainItem = name` and `text = nil`.
    static func store(_ value: String, name: String) -> String? {
        switch TypeTextSecrets.store(value, name: name) {
        case .success: return nil
        case .failure(let failure): return failure.localizedDescription
        }
    }

    /// Removes the value from every preset backup that still holds it.
    /// Runs off the main thread; files are rewritten atomically.
    static func scrubBackups(secret: String, in directory: URL = PresetManager.configuredBackupDirectory,
                             completion: @escaping @MainActor (Outcome) -> Void) {
        guard secret.count >= PresetSecretScrubber.minimumLength else { completion(Outcome(backupsCleaned: 0, backupsFailed: 0)); return }
        DispatchQueue.global(qos: .utility).async {
            var cleaned = 0, failed = 0, unread = 0
            // The selected folder may also contain unrelated JSON, even a
            // copy of a preset. Only a verified pair belongs to this installation.
            do {
                let store = try PresetBackupFolder(directory.resolvingSymlinksInPath())
                for pair in store.pairs {
                    let file = store.url(pair)
                    guard let data = try? store.contents(pair).preset else { unread += 1; continue }
                    guard let result = PresetSecretScrubber.scrub(data, secret: secret) else { continue }
                    let slot = AOMFileSlot(file)
                    let staged = slot.staged()
                    do {
                        let fd = open(staged.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
                        guard fd >= 0 else { failed += 1; continue }
                        defer { try? FileManager.default.removeItem(at: staged) }
                        let writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                        try writer.write(contentsOf: result.data)
                        try writer.close()
                        guard try store.contents(pair).preset == data else { failed += 1; continue }
                        try slot.publish(staged)
                        cleaned += 1
                    } catch {
                        failed += 1
                    }
                }
            } catch {
                if FileManager.default.fileExists(atPath: directory.path) { unread = 1 }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(Outcome(backupsCleaned: cleaned, backupsFailed: failed, backupsUnread: unread)) }
            }
        }
    }
}

/// The step editor's Keychain part: the item's name, whether it exists,
/// Store Value… and Move Typed Text to the Keychain.
struct TypeTextKeychainEditor: View {
    let trigger: Trigger
    let action: TriggerAction
    /// The step's typed text now (empty once moved).
    @Binding var typedText: String
    let save: ((inout TriggerAction) -> Void) -> Void

    @State private var name: String
    @State private var storing = false
    @State private var value = ""
    @State private var status: String?
    @State private var refresh = 0
    /// Nil until the Keychain has answered. 9.2 (re-review 04-32): it was
    /// asked at every pass of the editor, on the main thread.
    @State private var isStored: Bool?
    /// The names in the Keychain while the sheet is open.
    @State private var taken: Set<String> = []

    /// What the answer stands for: the item's name and the last change to it.
    private struct Asked: Hashable { var item: String?; var change: Int }

    init(trigger: Trigger, action: TriggerAction, typedText: Binding<String>, save: @escaping ((inout TriggerAction) -> Void) -> Void) {
        self.trigger = trigger
        self.action = action
        _typedText = typedText
        self.save = save
        _name = State(initialValue: action.parameters.keychainItem ?? "")
    }

    private var usesKeychain: Bool { !(action.parameters.keychainItem ?? "").isEmpty }

    var body: some View {
        Group { rows }
            .aomSheet(isPresented: $storing) { storeSheet }
            .task(id: Asked(item: action.parameters.keychainItem, change: refresh)) {
                let item = action.parameters.keychainItem ?? ""
                let found = item.isEmpty ? nil : await Task.detached { TypeTextSecrets.exists(item) }.value
                if !Task.isCancelled, isStored != found { isStored = found }
            }
    }

    @ViewBuilder private var rows: some View {
        let exists = isStored ?? true
        if usesKeychain {
            AOMSettingRow("Keychain item", detail: exists ? "Stored in the login Keychain" : "Not in the Keychain yet: Store Value…",
                          symbol: exists ? "key.fill" : "key") {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: AOMRowControlMetrics.fieldWidth)
                    .onSubmit(rename)
            }
            .id(refresh)
            AOMToggleRow("Ask for Touch ID first", detail: "Or the login password, each time it types",
                         symbol: "touchid",
                         isOn: Binding(get: { action.parameters.keychainRequiresAuth ?? false },
                                       set: { on in save { $0.parameters.keychainRequiresAuth = on } }))
            HStack(spacing: AOMSpace.x2) {
                Button(exists ? "Replace Value…" : "Store Value…") { value = ""; storing = true }
                Button("Type Plain Text Instead") {
                    save { $0.parameters.keychainItem = nil; $0.parameters.keychainRequiresAuth = nil }
                }
                Spacer(minLength: 0)
            }
            .aomRowInset()
            AOMEditorNote("After an AOM update, macOS asks once for your login password before AOM can read the item.")
        } else if typedText.count >= PresetSecretScrubber.minimumLength {
            HStack(spacing: AOMSpace.x2) {
                Button("Move Text to Keychain") { moveToKeychain() }
                    .help("Keeps the value in the login Keychain and only its name in the preset, then removes it from preset backups")
                Spacer(minLength: 0)
            }
            .aomRowInset()
        } else {
            HStack(spacing: AOMSpace.x2) {
                Button("Type a Keychain Item…") {
                    name = TypeTextKeychainMigration.suggestedName(for: trigger)
                    value = ""
                    storing = true
                }
                Spacer(minLength: 0)
            }
            .aomRowInset()
        }
        if let status {
            Text(status)
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .aomRowInset()
        }
    }

    private var storeSheet: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Store in the Keychain").font(AOMFont.section)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
            SecureField("Value", text: $value)
                .textFieldStyle(.roundedBorder)
            // 9.3.1: another step can type this item. Its value was replaced
            // without a word when the name was used before.
            if replacesAnother {
                Label("“\(trimmedName)” is in the Keychain already. Store replaces its value for every step that types it.",
                      systemImage: "exclamationmark.triangle")
                    .aomText(AOMFont.caption, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Only the name is saved in the preset.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    storing = false
                    name = action.parameters.keychainItem ?? ""
                }
                .keyboardShortcut(.cancelAction)
                Button("Store") { storeTyped() }.aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(value.isEmpty || !TypeTextSecrets.isValidName(name))
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 380)
        .task { taken = await Task.detached { Set(TypeTextSecrets.names()) }.value }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var replacesAnother: Bool { trimmedName != action.parameters.keychainItem && taken.contains(trimmedName) }

    private func storeTyped() {
        let trimmed = trimmedName
        if let failure = TypeTextKeychainMigration.store(value, name: trimmed) {
            status = failure
        } else {
            save { $0.parameters.keychainItem = trimmed; $0.parameters.text = nil }
            typedText = ""
            status = "Stored “\(trimmed)” in the login Keychain."
        }
        value = ""
        storing = false
        refresh += 1
    }

    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TypeTextSecrets.isValidName(trimmed), trimmed != action.parameters.keychainItem else { return }
        save { $0.parameters.keychainItem = trimmed }
        refresh += 1
    }

    /// Store, point the step at the item, clear the text, then clean backups.
    private func moveToKeychain() {
        let secret = typedText
        let itemName = TypeTextKeychainMigration.suggestedName(for: trigger)
        if let failure = TypeTextKeychainMigration.store(secret, name: itemName) {
            status = failure
            return
        }
        save { $0.parameters.keychainItem = itemName; $0.parameters.text = nil }
        typedText = ""
        name = itemName
        status = "Moved to the Keychain as “\(itemName)”. Cleaning preset backups…"
        TypeTextKeychainMigration.scrubBackups(secret: secret) { outcome in
            var words = "Moved to the Keychain as “\(itemName)”."
            if outcome.backupsCleaned > 0 {
                words += " Removed it from \(outcome.backupsCleaned) preset backup\(outcome.backupsCleaned == 1 ? "" : "s")."
            } else if outcome.backupsFailed == 0, outcome.backupsUnread == 0 {
                words += " No preset backup held it."
            }
            if outcome.backupsUnread > 0 { words += " Some preset backups couldn’t be read and may still hold it." }
            if outcome.backupsFailed > 0 {
                words += " \(outcome.backupsFailed) backup\(outcome.backupsFailed == 1 ? "" : "s") couldn't be rewritten; delete them in Settings › Advanced."
            }
            status = words
        }
        refresh += 1
    }
}
