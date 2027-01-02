import AOMCore
import AppKit
import SwiftUI

/// 7.28 (Step Two): the 2FA Codes window. Locked until Touch ID or the
/// login password; a click on a code copies it (cleared after 30 s).
struct TwoFactorView: View {
    @ObservedObject var vault: TwoFactorVault
    @State private var link = ""
    @State private var name = ""
    @State private var status: String?
    @State private var scanning = false
    @State private var filter = ""
    @State private var confirmRemoval: TwoFactorVault.Account?
    @State private var adding = false
    @State private var copied: TwoFactorVault.Account.ID?

    var body: some View {
        Group {
            if vault.isUnlocked { unlocked } else { locked }
        }
        .frame(minWidth: 440, minHeight: 420)
        .background(AOMColor.canvas)
        .onDisappear { vault.lock() }
        // 9.3.1: a secret pasted and not added stayed in the window's memory
        // behind the lock, and its popover opened again with the next unlock.
        .onChange(of: vault.unlockedUntil == nil) { _, isLocked in
            if isLocked { link = ""; name = ""; adding = false; confirmRemoval = nil; copied = nil }
        }
        .alert("Remove this account?", isPresented: Binding(get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } })) {
            Button("Remove", role: .destructive) { if let account = confirmRemoval { remove(account) }; confirmRemoval = nil }
            Button("Cancel", role: .cancel) { confirmRemoval = nil }
        } message: {
            Text("Its secret is deleted from the keychain. Keep another way into the account before you remove it.")
        }
    }

    // MARK: Locked

    private var locked: some View {
        VStack(spacing: AOMSpace.x3) {
            Spacer(minLength: 0)
            AOMTitleMark("lock.shield", font: .system(size: AOMDisplaySize.glyph))
            Text("Locked").font(AOMFont.focus).foregroundStyle(AOMColor.text).accessibilityAddTraits(.isHeader)
            Text("\(vault.accounts.count) account\(vault.accounts.count == 1 ? "" : "s") · secrets stay in your keychain")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            Button("Unlock") { Task { _ = await vault.unlock() } }
                .aomPrimaryButton()
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .help("Touch ID, an Apple Watch or your login password")
            if let message = vault.message {
                Text(message).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Unlocked

    private var shown: [TwoFactorVault.Account] {
        TOTP.matches(vault.accounts, query: filter) { "\($0.issuer) \($0.name)" }
    }

    /// 9.0: one list of accounts, each a whole row to click — the issuer's
    /// initial on its own colour, the code large, a ring that empties. The
    /// top code used to be repeated at 26 pt over the same list.
    private var unlocked: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                TextField("Find an account", text: $filter)
                    .onSubmit { if let top = shown.first { copy(top) } }
                    .aomSearchBox($filter)
                Button { adding = true } label: { Label("Add", systemImage: "plus") }
                    .aomPopover(isPresented: $adding, arrowEdge: .bottom) { addForm }
                Button { vault.lock() } label: { Label("Lock", systemImage: "lock.fill") }
            }
            .controlSize(.large)
            .padding(AOMSpace.x4)
            if shown.isEmpty {
                AOMEmptyState(vault.accounts.isEmpty ? "No accounts yet" : "No match",
                              systemImage: vault.accounts.isEmpty ? "qrcode.viewfinder" : "magnifyingglass",
                              message: vault.accounts.isEmpty ? "Show a site's QR code on the screen and scan it." : "No account matches “\(filter)”.") {
                    if vault.accounts.isEmpty {
                        Button(scanning ? "Scanning…" : "Scan QR Code") { scan() }.disabled(scanning).aomPrimaryButton()
                    } else {
                        Button("Clear Search") { filter = "" }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: AOMSpace.x2) { ForEach(shown) { row($0) } }
                        .padding(.horizontal, AOMSpace.x4)
                        .padding(.bottom, AOMSpace.x4)
                }
                .scrollIndicators(.aomQuiet)
            }
            if let line = status ?? vault.message {
                Text(line).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).help(line)
                    .padding(.horizontal, AOMSpace.x4)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.actionBarHeight, alignment: .leading)
            }
        }
        .aomButtonDefaults()
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Add an Account").aomText(AOMFont.section, AOMColor.text)
            Button { scan() } label: { Label(scanning ? "Scanning…" : "Scan QR Code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity) }
                .aomPrimaryButton().controlSize(.large).disabled(scanning)
                .help("Reads the QR codes on the screen under the pointer")
            Text("Or paste a link").aomText(AOMFont.callout, AOMColor.textGuide)
            TextField("otpauth:// link or secret", text: $link).textFieldStyle(.roundedBorder)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            Button("Add") { add() }.disabled(!canAdd)
        }
        .onSubmit { if canAdd { add() } }
        .padding(AOMSpace.x4)
        .frame(width: AOMSize.helpPopoverWidth)
    }

    /// Pure: the same colour for an issuer every time.
    static func tint(_ name: String) -> AOMTint {
        let family: [AOMTint] = [.blue, .orange, .teal, .indigo, .rose, .green, .amber, .sky, .purple, .fuchsia]
        // FNV-1a and a mix, started where the services people use most land
        // on different colours.
        var hash = name.lowercased().unicodeScalars.reduce(UInt32(887)) { ($0 ^ $1.value) &* 0x0100_0193 }
        hash ^= hash >> 15
        hash = hash &* 0x2C1B_3C6D
        hash ^= hash >> 12
        return family[Int(hash % UInt32(family.count))]
    }

    private func row(_ account: TwoFactorVault.Account) -> some View {
        Button { copy(account) } label: {
            HStack(spacing: AOMSpace.x3) {
                Text(String(account.title.prefix(1)).uppercased())
                    .font(AOMFont.section)
                    .foregroundStyle(.white)
                    .frame(width: AOMIcon.actionTile, height: AOMIcon.actionTile)
                    .background(Self.tint(account.title).tile, in: RoundedRectangle(cornerRadius: AOMIconTile.radius(AOMIcon.actionTile), style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(account.title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                    Text(copied == account.id ? "Copied, clears in 30 s" : account.subtitle)
                        .aomText(AOMFont.callout, copied == account.id ? AOMColor.successText : AOMColor.textGuide).lineLimit(1)
                }
                Spacer(minLength: AOMSpace.x2)
                TwoFactorFigure(vault: vault, account: account)
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
        }
        .buttonStyle(AOMCardButtonStyle())
        .help("Copy the code; cleared from the clipboard after 30 seconds")
        .contextMenu {
            Button("Copy Code") { copy(account) }
            Button("Remove…", role: .destructive) { confirmRemoval = account }
        }
    }

    private func copy(_ account: TwoFactorVault.Account) {
        guard vault.copy(account) else { return }
        copied = account.id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == account.id { copied = nil }
        }
    }

    private func scan() {
        scanning = true
        Task {
            status = await vault.scanScreen()
            scanning = false
            adding = false
        }
    }

    private var canAdd: Bool { !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 9.3.1: the line at the foot kept "Added GitHub." after it was removed,
    /// and in front of the reason it couldn't be.
    private func remove(_ account: TwoFactorVault.Account) {
        status = nil
        vault.message = nil
        if vault.remove(account), vault.message == nil { status = "Removed \(account.title)." }
    }

    private func add() {
        do {
            let account = try vault.add(link: link, fallbackName: name.trimmingCharacters(in: .whitespaces))
            status = "Added \(account.title)."
            link = ""
            name = ""
            adding = false
        } catch {
            status = error.localizedDescription
        }
    }
}

/// The code and the ring that empties: all that moves each second. 9.2
/// (re-review 04-23): every row was drawn again with them.
private struct TwoFactorFigure: View {
    let vault: TwoFactorVault
    let account: TwoFactorVault.Account

    var body: some View {
        // On the whole second, so all rows move together.
        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)) { context in
            let remaining = TOTP.remaining(at: context.date, period: account.period)
            let ending = remaining <= 5
            let code = vault.code(for: account, at: context.date)
            // 9.3.1: VoiceOver heard the seconds and never the code; digit by digit.
            let spoken: String = code.map { "Code \($0.map(String.init).joined(separator: " ")), \(remaining) seconds left" } ?? "Code missing"
            HStack(spacing: AOMSpace.x3) {
                Text(code.map(TOTP.grouped) ?? "missing")
                    .aomText(AOMFont.focusCode, ending ? AOMColor.warningText : AOMColor.text)
                    .contentTransition(.numericText())
                AOMRing(fraction: Double(remaining) / Double(max(1, account.period)), tint: ending ? .amber : .blue, lineWidth: 3.5)
                    .frame(width: AOMSpace.x6, height: AOMSpace.x6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        }
    }
}

extension AOMFileToolsLauncher {
    /// 7.28: the 2FA Codes window.
    @MainActor
    static func twoFactorCodes() {
        AOMToolWindows.shared.show("twofactor", title: "2FA Codes", size: NSSize(width: 520, height: 580),
                                   minSize: NSSize(width: 440, height: 420), autosave: "AOMTwoFactorWindow") {
            TwoFactorView(vault: TwoFactorVault.shared)
        }
        Task { @MainActor in _ = await TwoFactorVault.shared.unlock() }
    }
}
