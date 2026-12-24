import AOMCore
import AppKit
import FinderSync
import SwiftUI

/// 9.4, on Files: what AOM adds to Finder itself.
struct InFinderSection: View {
    @State private var showsMenu = false
    @State private var isAllowed = true
    @AppStorage(AOMExtra.finderMenu.key) private var menuIsOn = false

    var body: some View {
        AOMSection("In Finder",
                   help: "Cutting copies nothing and deletes nothing: Finder itself moves the files when you paste, asks when a name is taken, and undoes it with ⌘Z. Esc or another copy calls the cut off.") {
            AOMExtraSwitchRow(.finderCut)
            AOMExtraAccessNotice(.finderCut)
            AOMExtraOptions(.finderCut) {
                AOMSettingRow("Return opens the selection", detail: "Instead of renaming; a second click on the name renames", indent: true) {
                    AOMStoredSwitch(title: "Return opens the selection", key: FinderCut.returnOpensKey, usual: false)
                }
            }
            AOMExtraSwitchRow(.finderMenu, help: "Copying and moving go into AOM’s list of tasks, where they can be stopped. In iCloud Drive or Dropbox other apps’ items may stand beside AOM’s.")
            if menuIsOn, !isAllowed {
                AOMNotice(.warning, "macOS keeps the menu off", detail: "Turn on AOM Finder Menu in the window that opens, then right-click in Finder.") {
                    Button("Allow…") { FIFinderSyncController.showExtensionManagementInterface() }
                }
                .aomRowInset()
            }
            if menuIsOn { AOMDisclosureRows("Items of the menu", isExpanded: $showsMenu) { FinderMenuOptions() } }
            AOMSettingRow(AOMExtra.archivePreview.title, detail: AOMExtra.archivePreview.detail, symbol: AOMExtra.archivePreview.symbol,
                          help: "macOS has the switch: System Settings › General › Login Items & Extensions › Quick Look. Nothing is unpacked, and a Korean name from Windows reads as it should.") {
                Button("Extensions…") { Self.openExtensions() }.controlSize(.small)
            }
        }
        .onAppear { look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        let now = PresetManager.isUIPreview || FinderMenuHost.isAllowed
        if now != isAllowed { isAllowed = now }
    }

    static func openExtensions() {
        guard !PresetManager.isUIPreview, let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Which items, in which order, and what they need to know.
struct FinderMenuOptions: View {
    @State private var items = FinderMenuOptions.stored()
    @AppStorage(FinderMenuHost.typesKey) private var types = "txt, md"
    @AppStorage(FinderMenuHost.terminalKey) private var terminal = FinderMenuHost.appleTerminal
    @State private var folders = UserDefaults.standard.stringArray(forKey: FinderMenuHost.foldersKey) ?? []

    struct Entry: Identifiable, Equatable {
        let item: FinderMenuPlan.Item
        var isOn: Bool
        var id: String { item.rawValue }
    }

    /// Those that are on in their order, the others after them.
    static func stored(_ defaults: UserDefaults = .standard) -> [Entry] {
        let on = FinderMenuHost.plan(isOn: true, defaults).items
        return on.map { Entry(item: $0, isOn: true) } + FinderMenuPlan.Item.allCases.filter { !on.contains($0) }.map { Entry(item: $0, isOn: false) }
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(items.filter(\.isOn).map(\.item.rawValue), forKey: FinderMenuHost.itemsKey)
        defaults.set(folders, forKey: FinderMenuHost.foldersKey)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
    }

    var body: some View {
        AOMReorderStack(items: items, name: \.item.title, move: { from, to in
            items.insert(items.remove(at: from), at: to)
            save()
        }) { entry, _, handle in
            HStack(spacing: AOMSpace.x2) {
                handle
                Image(systemName: entry.item.symbol).foregroundStyle(AOMColor.textSecondary).frame(width: AOMIcon.listBadge).accessibilityHidden(true)
                Text(entry.item.title).aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                Toggle(entry.item.title, isOn: Binding(get: { entry.isOn }, set: { on in
                    if let index = items.firstIndex(where: { $0.id == entry.id }) { items[index].isOn = on }
                    save()
                }))
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
        }
        AOMSettingRow("New files are", detail: "Endings, with commas between them", indent: true) {
            TextField("New files are", text: $types)
                .textFieldStyle(.roundedBorder)
                .frame(width: AOMSpace.x12 * 3)
                .onSubmit {
                    let clean = FinderMenuHost.types(types)
                    types = clean.isEmpty ? "txt, md" : clean.joined(separator: ", ")
                    save()
                }
        }
        AOMAppField("Terminal", none: "Terminal", bundleID: Binding(get: { terminal }, set: {
            terminal = $0.isEmpty ? FinderMenuHost.appleTerminal : $0
            save()
        }))
        .aomRowInset()
        AOMSettingRow("Folders to copy or move to", detail: folders.isEmpty ? "Up to \(FinderMenuPlan.mostFolders)" : nil, indent: true) {
            Button("Add Folder…") { add() }.controlSize(.small).disabled(folders.count >= FinderMenuPlan.mostFolders)
        }
        ForEach(folders, id: \.self) { path in
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "folder").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                Text((path as NSString).abbreviatingWithTildeInPath).aomText(AOMFont.callout, AOMColor.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                AOMIconButton("minus.circle", label: "Remove \((path as NSString).lastPathComponent)") {
                    folders.removeAll { $0 == path }
                    save()
                }
            }
            .aomRowInset()
        }
    }

    private func add() {
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: true)
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        let new = panel.urls.map(\.path).filter { !folders.contains($0) }
        folders = Array((folders + new).prefix(FinderMenuPlan.mostFolders))
        save()
    }
}
