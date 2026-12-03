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

    var body: some View {
        Group {
            if vault.isUnlocked { unlocked } else { locked }
        }
        .frame(minWidth: 440, minHeight: 420)
        .background(AOMColor.canvas)
        .onDisappear { vault.lock() }
        .alert("Remove this account?", isPresented: Binding(get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } })) {
            Button("Remove", role: .destructive) { if let account = confirmRemoval { vault.remove(account) }; confirmRemoval = nil }
            Button("Cancel", role: .cancel) { confirmRemoval = nil }
        } message: {
            Text("Its secret is deleted from the keychain. Keep another way into the account before you remove it.")
        }
    }

    // MARK: Locked

    private var locked: some View {
        VStack(spacing: AOMSpace.x3) {
            Spacer(minLength: 0)
            Image(systemName: "lock.shield")
                .font(.system(size: AOMIcon.hudGlyph, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textSecondary)
                .accessibilityHidden(true)
            Text("Locked").font(AOMFont.focus).foregroundStyle(AOMColor.text).accessibilityAddTraits(.isHeader)
            Text("\(vault.accounts.count) account\(vault.accounts.count == 1 ? "" : "s") · secrets stay in your keychain")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
            Button("Unlock") { Task { _ = await vault.unlock() } }
                .buttonStyle(AOMPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .help("Touch ID, an Apple Watch or your login password")
            if let message = vault.message {
                Text(message).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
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

    private var unlocked: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let top = shown.first
            AOMToolScaffold(focus: top.flatMap { vault.code(for: $0, at: context.date) }.map(TOTP.grouped),
                            detail: top.map { account in
                                let remaining = TOTP.remaining(at: context.date, period: account.period)
                                return "\(account.title) · \(remaining) s"
                            },
                            focusFont: AOMFont.focusCode,
                            help: "Return copies the top code; any code copies with a click. Copied codes leave the clipboard after 30 seconds.",
                            helpTopic: "2FA Codes", showsStatus: (status ?? vault.message) != nil) {
                TextField("Find an account", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit { if let top { vault.copy(top) } }
                Spacer(minLength: AOMSpace.x2)
                Button(scanning ? "Scanning…" : "Scan QR Code") { scan() }
                    .disabled(scanning)
                    .help("Reads the QR codes on the screen under the pointer")
                Button("Lock") { vault.lock() }
                if let top {
                    Button("Copy") { vault.copy(top) }
                        .buttonStyle(AOMPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            } content: {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    AOMToolListCard("Accounts", detail: vault.accounts.isEmpty ? nil : "\(vault.accounts.count)", isEmpty: shown.isEmpty) {
                        List(shown) { account in row(account, now: context.date) }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                    } empty: {
                        AOMEmptyState(vault.accounts.isEmpty ? "No accounts yet" : "No match",
                                      systemImage: vault.accounts.isEmpty ? "qrcode.viewfinder" : "magnifyingglass",
                                      message: vault.accounts.isEmpty ? "Scan a QR code or paste a link below." : "No account matches “\(filter)”.") {
                            if vault.accounts.isEmpty {
                                Button("Scan QR Code") { scan() }.disabled(scanning)
                            } else {
                                Button("Clear Search") { filter = "" }
                            }
                        }
                    }
                    AOMSectionCard("Add an Account") {
                        HStack(spacing: AOMSpace.x2) {
                            TextField("otpauth:// link or secret", text: $link).textFieldStyle(.roundedBorder)
                            TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 110)
                            Button("Add") { add() }.disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            } status: {
                if let status = status ?? vault.message { Text(status).truncationMode(.tail).help(status) }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ account: TwoFactorVault.Account, now: Date) -> some View {
        let code = vault.code(for: account, at: now)
        let remaining = TOTP.remaining(at: now, period: account.period)
        let ending = remaining <= 5
        return HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(account.title).font(AOMFont.headline).foregroundStyle(AOMColor.text).lineLimit(1)
                if !account.subtitle.isEmpty {
                    Text(account.subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: AOMSpace.x2)
            Button { vault.copy(account) } label: {
                Text(code.map(TOTP.grouped) ?? "missing")
                    .font(AOMFont.monoNumber)
                    .foregroundStyle(ending ? AOMColor.warningText : AOMColor.text)
            }
            .buttonStyle(.plain)
            .help("Copy; cleared from the clipboard after 30 seconds")
            .accessibilityLabel("Copy code for \(account.title)")
            ZStack {
                Circle().stroke(AOMColor.track, lineWidth: 2.5)
                Circle().trim(from: 0, to: CGFloat(remaining) / CGFloat(max(1, account.period)))
                    .stroke(ending ? AOMColor.warning : AOMColor.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityLabel("\(remaining) seconds left")
        }
        .frame(minHeight: AOMSize.listRowDouble)
        .contextMenu {
            Button("Copy Code") { vault.copy(account) }
            Button("Remove…", role: .destructive) { confirmRemoval = account }
        }
    }

    private func scan() {
        scanning = true
        Task {
            status = await vault.scanScreen()
            scanning = false
        }
    }

    private func add() {
        do {
            let account = try vault.add(link: link, fallbackName: name.trimmingCharacters(in: .whitespaces))
            status = "Added \(account.title)."
            link = ""
            name = ""
        } catch {
            status = error.localizedDescription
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
