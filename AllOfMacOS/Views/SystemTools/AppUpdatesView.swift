import AOMCore
import AppKit
import SwiftUI

/// 9.5: the updates of all apps in one list, whoever they come from.
struct AppUpdatesView: View {
    static let window = "appUpdates"

    @ObservedObject var model: AppUpdatesModel
    @ObservedObject private var brew = HomebrewModel.shared
    @State private var showsUnknown = false

    /// The window says its own name; this says what it found.
    private var focus: String {
        guard model.checkedAt != nil else { return "Checking…" }
        let count = model.updates.count
        return count == 0 ? "No Updates" : count == 1 ? "1 Update" : "\(count) Updates"
    }

    var body: some View {
        AOMToolScaffold(focus: focus,
                        help: "Asks each app’s own update address, and Apple for apps from the App Store. That happens when this window opens and with Check Again. AOM installs nothing: the app or the App Store does.",
                        helpTopic: "App Updates", showsStatus: false, barOnFocus: true) {
            if model.isChecking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
            Button("Check Again") { model.check() }.disabled(model.isChecking)
        } content: {
            content
        }
        .frame(minWidth: 520, minHeight: 340)
        .onAppear { model.opened() }
        .onDisappear { model.stop() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("appUpdates.list", ["updates": model.updates.count, "current": model.current.count])
#endif
    }

    @ViewBuilder private var content: some View {
        if model.checkedAt == nil {
            ProgressView("Checking…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    if model.updates.isEmpty {
                        AOMNotice(info: "Everything That Could Be Checked Is Up to Date", detail: "\(model.current.count) apps answered.")
                    } else {
                        AOMSection("New Versions") { rows(model.updates) }
                    }
                    if brew.brew != nil {
                        AOMSection("Homebrew") {
                            AOMSettingRow(brew.outdated.map { $0.isEmpty ? "Everything up to date" : "\($0.count) outdated" } ?? "Not checked yet",
                                          detail: "Command-line tools, and apps that were installed with brew", symbol: "mug") {
                                Button("Open Homebrew") {
                                    AppDelegate.current?.showMainWindow(on: .tools)
                                    brew.present(.outdated, refresh: true)
                                }
                            }
                        }
                    }
                    if !model.current.isEmpty { AOMSection("Up to Date", detail: "\(model.current.count)") { rows(model.current) } }
                    if !model.unknown.isEmpty {
                        AOMSection("Not Known", detail: "\(model.unknown.count)") {
                            DisclosureGroup("These don’t say where their updates are. Most look for them by themselves.", isExpanded: $showsUnknown) { rows(model.unknown) }
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                                .padding(.horizontal, AOMSpace.rowInset)
                                .padding(.vertical, AOMSpace.x2)
                        }
                    }
                }
            }
            .scrollIndicators(.aomQuiet)
        }
    }

    private func rows(_ rows: [AppUpdatesModel.Row]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { AOMDivider().padding(.leading, AOMSpace.rowInset) }
                AppUpdateRow(row: row, model: model)
            }
        }
    }
}

struct AppUpdateRow: View {
    let row: AppUpdatesModel.Row
    let model: AppUpdatesModel

    private var words: String {
        guard row.isUpdate, let latest = row.latest else { return row.app.version }
        return "\(row.app.version) \u{2192} \(latest.version)"
    }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: row.app.url.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(row.app.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).truncationMode(.middle)
                Text(words).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x2)
            if row.isUpdate {
                Button(row.app.source == .store ? "Open App Store" : "Open App") { model.update(row) }
                    .help(row.app.source == .store ? "Its page in the App Store has the update" : "The app offers the update once it runs")
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .accessibilityElement(children: .combine)
    }
}

extension AOMFileToolsLauncher {
    static func appUpdates() {
        AOMToolWindows.shared.show(AppUpdatesView.window, title: "App Updates", size: NSSize(width: 620, height: 560),
                                   minSize: NSSize(width: 520, height: 340), autosave: "AOMAppUpdatesWindow") {
            AppUpdatesView(model: .shared)
        }
    }
}
