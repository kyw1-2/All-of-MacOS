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
        VStack(alignment: .leading, spacing: 12) {
            if vault.isUnlocked {
                unlocked
            } else {
                locked
            }
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 360)
        .onDisappear { vault.lock() }
        .alert("Remove this account?", isPresented: Binding(get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } })) {
            Button("Remove", role: .destructive) { if let account = confirmRemoval { vault.remove(account) }; confirmRemoval = nil }
            Button("Cancel", role: .cancel) { confirmRemoval = nil }
        } message: {
            Text("Its secret is deleted from the keychain. Keep another way into the account before you remove it.")
        }
    }

    private var locked: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "lock.shield").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("2FA Codes are locked").font(.headline)
            Text("\(vault.accounts.count) account\(vault.accounts.count == 1 ? "" : "s") on this Mac. Secrets stay in your keychain.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Unlock with Touch ID or Password") { Task { _ = await vault.unlock() } }
                .keyboardShortcut(.defaultAction)
            if let message = vault.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var shown: [TwoFactorVault.Account] {
        TOTP.matches(vault.accounts, query: filter) { "\($0.issuer) \($0.name)" }
    }

    private var unlocked: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Filter", text: $filter).textFieldStyle(.roundedBorder)
                Button("Lock") { vault.lock() }
            }
            if vault.accounts.isEmpty {
                Text("No accounts yet. Scan a QR code on screen, or paste an otpauth:// link or a secret below.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                List(shown) { account in
                    row(account, now: context.date)
                }
                .listStyle(.inset)
            }
            Divider()
            HStack {
                TextField("otpauth://totp/… or a base32 secret", text: $link).textFieldStyle(.roundedBorder)
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 110)
                Button("Add") { add() }.disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                Button(scanning ? "Scanning…" : "Scan QR Code on Screen") {
                    scanning = true
                    Task {
                        status = await vault.scanScreen()
                        scanning = false
                    }
                }
                .disabled(scanning)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
    }

    private func row(_ account: TwoFactorVault.Account, now: Date) -> some View {
        let code = vault.code(for: account, at: now)
        let remaining = TOTP.remaining(at: now, period: account.period)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.title).font(.body.weight(.semibold))
                if !account.subtitle.isEmpty { Text(account.subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button {
                vault.copy(account)
            } label: {
                Text(code.map(TOTP.grouped) ?? "missing")
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .foregroundStyle(remaining <= 5 ? Color.orange : Color.primary)
            }
            .buttonStyle(.plain)
            .help("Copy; cleared from the clipboard after 30 seconds")
            .accessibilityLabel("Copy code for \(account.title)")
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: CGFloat(remaining) / CGFloat(max(1, account.period)))
                    .stroke(remaining <= 5 ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(remaining)").font(.system(size: 9, weight: .medium, design: .rounded))
            }
            .frame(width: 24, height: 24)
            .accessibilityLabel("\(remaining) seconds left")
        }
        .contextMenu {
            Button("Copy Code") { vault.copy(account) }
            Button("Remove…", role: .destructive) { confirmRemoval = account }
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
        AOMToolWindows.shared.show("twofactor", title: "2FA Codes", size: NSSize(width: 480, height: 520),
                                   minSize: NSSize(width: 420, height: 360), autosave: "AOMTwoFactorWindow") {
            TwoFactorView(vault: TwoFactorVault.shared)
        }
        Task { @MainActor in _ = await TwoFactorVault.shared.unlock() }
    }
}
