import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.25: System Tools › Network › Hotspot Saver.
struct HotspotSaverSheet: View {
    @ObservedObject var model: HotspotSaver
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HotspotSaver.Key.enabled) private var enabled = false
    @AppStorage(HotspotSaver.Key.reopen) private var reopen = true
    @AppStorage(HotspotSaver.Key.budgetMB) private var budgetMB = 0.0
    @AppStorage(HotspotSaver.Key.keepClosed) private var keepClosed = false
    /// The listed apps, looked up when the list changes (9.2, re-review 12-37):
    /// each row asked for its app three times with every drawing.
    @State private var rows: [Row] = []

    private struct Row: Identifiable {
        let id: String
        let name: String
        let path: String?

        init(_ bundleID: String) {
            id = bundleID
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            path = url?.path
            name = url.map(HotspotSaver.name(of:)) ?? bundleID
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hotspot Saver").font(AOMFont.title)
                Text("On an iPhone hotspot or tethering, quit the apps that eat data and watch a daily budget.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
            Form {
                Toggle("Hotspot Saver", isOn: Binding(get: { enabled }, set: { model.setEnabled($0); enabled = $0 }))
                LabeledContent("Connection") {
                    Text(status).foregroundStyle(model.isCostly ? AOMColor.warningText : AOMColor.textGuide)
                }
                Section("Quit on a hotspot") {
                    ForEach(rows) { row in
                        HStack {
                            if let path = row.path {
                                Image(nsImage: AOMIconCache.file(path)).resizable().frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                            }
                            Text(row.name)
                            if model.paused.contains(row.id) {
                                Text("Quit for now").font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                            }
                            Spacer()
                            Button { model.apps.removeAll { $0 == row.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).accessibilityLabel("Remove \(row.name)")
                        }
                    }
                    Button("Add App…", action: addApp)
                    Toggle("Keep them closed while on the hotspot", isOn: $keepClosed)
                    Toggle("Open them again after", isOn: $reopen)
                }
                Section("Daily budget") {
                    Stepper(budgetMB > 0 ? "\(Int(budgetMB)) MB a day" : "No budget", value: $budgetMB, in: 0...20_000, step: 250)
                    LabeledContent("Used today on hotspots") {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(model.todayBytes), countStyle: .file)).monospacedDigit()
                    }
                }
            }
            .formStyle(.grouped)
            AOMFootnote("Hotspot Saver quits apps instead of blocking them", detail: "macOS lets an app block other apps' traffic only through a network filter signed by Apple, which AOM doesn't have, so Hotspot Saver quits the apps instead. You're told at 80 % and 100 % of the budget.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            HStack { Spacer(); Button("Done") { dismiss() }.aomPrimaryButton().keyboardShortcut(.defaultAction) }
        }
        .padding(AOMSpace.x5)
        .frame(width: 520, height: 560)
        .onChange(of: model.apps, initial: true) { _, apps in rows = apps.map(Row.init) }
    }

    private var status: String {
        guard enabled else { return "Not watched" }
        let name = model.interfaceName.map { " (\($0))" } ?? ""
        if model.isCostly { return "Hotspot or tethering\(name)" }
        if model.isConstrained { return "Low Data Mode\(name)" }
        return model.interfaceName == nil ? "Offline" : "Regular\(name)"
    }

    private func addApp() {
        let panel = AOMFilePicker.open(multiple: true, types: [.application], directory: URL(fileURLWithPath: "/Applications"))
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            .filter { $0 != Bundle.main.bundleIdentifier && !model.apps.contains($0) }
        model.apps += ids
    }
}
