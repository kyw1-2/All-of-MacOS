import AOMCore
import AppKit
import Combine
import ApplicationServices
import SwiftUI

// 7.10: the panes of the Menu Bar page, each after its Bartender 7 pane —
// General (GeneralPreferences.nib), Bar (BartenderBarSettingsView), Hotkeys
// (HotKeysPreferences.nib) and Advanced (AdvancedPreferences.nib), with the
// same labels where AOM does the same thing.

/// A settings value written through on change and read again whenever the
/// defaults change (the hide arrow's right-click menu changes some of the same settings).
private struct Pref<Value: Equatable>: DynamicProperty {
    @State private var value: Value
    private let read: () -> Value
    private let write: (Value) -> Void

    init(read: @escaping () -> Value, write: @escaping (Value) -> Void) {
        _value = State(initialValue: read())
        self.read = read
        self.write = write
    }

    var binding: Binding<Value> {
        Binding(get: { value }, set: { value = $0; write($0) })
    }

    func sync() {
        let fresh = read()
        if fresh != value { value = fresh }
    }
}

/// 7.13 (Gemini 7.12.1 #10): every defaults write in the app posts this; a
/// burst (statistics, a preset load) re-reads the panes once.
private let defaultsChanged = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
    .debounce(for: .milliseconds(150), scheduler: RunLoop.main)

// MARK: - General

/// 9.2.1: the macOS menu bar has no background of its own. On the page and in Settings alike.
struct MenuBarBackdropSettings: View {
    private let on = Pref(read: { MenuBarBackdrop.isOn }, write: { MenuBarBackdrop.isOn = $0 })
    private let strength = Pref(read: { MenuBarBackdrop.strength }, write: { MenuBarBackdrop.strength = $0 })

    var body: some View {
        VStack(spacing: 0) {
            AOMToggleRow("Tint behind the menu bar", detail: "Sets the bar apart from a white picture or window under it",
                         symbol: "menubar.rectangle", isOn: on.binding)
            AOMSettingRow("Strength", symbol: "circle.lefthalf.filled", indent: true, showsDivider: false) {
                AOMSegmented("Strength", selection: strength.binding) {
                    ForEach(MenuBarBackdropPlan.Strength.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .disabled(!on.binding.wrappedValue)
        }
        .onReceive(defaultsChanged) { _ in on.sync(); strength.sync() }
    }
}

struct MenuBarGeneralPane: View {
    @ObservedObject private var modules = AOMModuleSwitches.shared
    private let click = Pref(read: { MenuBarPrefs.showOnEmptyClick }, write: { MenuBarPrefs.showOnEmptyClick = $0; MenuBarTriggers.shared.reconfigure() })
    private let scroll = Pref(read: { MenuBarPrefs.showOnScroll }, write: { MenuBarPrefs.showOnScroll = $0; MenuBarTriggers.shared.reconfigure() })
    private let hover = Pref(read: { MenuBarHider.hoverReveal }, write: { MenuBarHider.hoverReveal = $0 })
    private let hoverShow = Pref(read: { MenuBarPrefs.hoverShowDelay }, write: { MenuBarPrefs.hoverShowDelay = $0 })
    private let hoverHide = Pref(read: { MenuBarPrefs.hoverHideDelay }, write: { MenuBarPrefs.hoverHideDelay = $0 })
    private let rehide = Pref(read: { MenuBarHider.rehideSeconds }, write: { MenuBarHider.shared.setRehideSeconds($0) })
    private let bar = Pref(read: { MenuBarHider.revealMode == .bar }, write: { MenuBarHider.revealMode = $0 ? .bar : .menuBar })
    private let icon = Pref(read: { MenuBarPrefs.toggleIcon }, write: { MenuBarPrefs.toggleIcon = $0; MenuBarHider.shared.refreshAppearance() })
    private let wide = Pref(read: { MenuBarPrefs.showAllWiderThan }, write: { MenuBarPrefs.showAllWiderThan = $0; MenuBarTriggers.shared.applyWideRule() })
    @State private var spacing = SystemToolsModel.MenuBarSpacing.current(spacing: SystemToolsModel.MenuBarSpacing.Store.live.read("NSStatusItemSpacing"))
    @State private var spacingBusy = false
    @State private var spacingMessage: String?

    private var on: Bool { modules.isOn(.menuBarHider) }

    var body: some View {
        AOMSection("Menu Bar Background") { MenuBarBackdropSettings() }
        AOMSection("Hiding") {
            AOMToggleRow("Hide menu bar icons", detail: on ? "The hide arrow in the menu bar shows and hides them" : "Off — every icon stays in the menu bar",
                         symbol: "eye.slash",
                         isOn: Binding(get: { modules.isOn(.menuBarHider) }, set: { modules.set(.menuBarHider, on: $0) }))
            AOMSettingRow("Right now", symbol: "hand.tap") {
                HStack(spacing: 6) {
                    Button("Show Hidden") { MenuBarHider.shared.revealFromTrigger() }
                    Button("Show All") { MenuBarHider.shared.revealFromTrigger(includeAlways: true) }
                    Button("Hide") { MenuBarHider.shared.hideFromTrigger() }
                }
            }
            .disabled(!on)
        }
        AOMSection("Show Hidden Menu Bar Items When:") {
            AOMSettingRow("Clicking the hide arrow in the menu bar", detail: "Always on · ⌥-click shows Always Hidden too", symbol: "chevron.left") {
                Image(systemName: "checkmark").foregroundStyle(AOMColor.textTertiary)
            }
            AOMToggleRow("Click on empty menu bar space", symbol: "cursorarrow.click", isOn: click.binding)
            AOMToggleRow("Swipe or scroll in menu bar", detail: "Down shows, up hides", symbol: "scroll", isOn: scroll.binding)
            AOMToggleRow("Hover over empty menu bar space", symbol: "cursorarrow.motionlines", isOn: hover.binding)
            AOMSettingRow("Delay before showing on hover", symbol: "timer", indent: true) {
                seconds(hoverShow.binding, [0, 0.2, 0.3, 0.5, 1, 2])
            }
            .disabled(!hover.binding.wrappedValue)
            AOMSettingRow("Delay before hiding after hover", symbol: "timer", indent: true) {
                seconds(hoverHide.binding, [0.5, 1, 2, 3, 5])
            }
            .disabled(!hover.binding.wrappedValue)
        }
        .disabled(!on)
        AOMSection("Automatically Rehide") {
            AOMSettingRow("Hide again after", detail: "Waits while a menu is open or the pointer is on the menu bar", symbol: "arrow.uturn.backward") {
                AOMPopUp("Hide again after", selection: rehide.binding) {
                    ForEach(MenuBarHider.rehideChoices, id: \.self) { Text($0 == 0 ? "Never" : "\(Int($0)) s").tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        }
        .disabled(!on)
        AOMSection("Bar") {
            AOMToggleRow("Show menu bar items in a bar below the menu bar",
                         detail: "Instead of putting the hidden icons back into the menu bar", symbol: "menubar.dock.rectangle",
                         isOn: bar.binding)
        }
        .disabled(!on)
        AOMSection("AOM Menu Bar Item") {
            AOMSettingRow("Menu bar icon", detail: "The button that shows and hides the icons", symbol: "photo") {
                AOMPopUp("Menu bar icon", selection: icon.binding) {
                    ForEach(MenuBarPrefs.ToggleIcon.allCases) { choice in
                        Label(choice.title, systemImage: choice.symbols.collapsed).tag(choice)
                    }
                }
                .labelsHidden().fixedSize()
            }
            AOMSettingRow("Menu bar item spacing", detail: spacingMessage ?? "Tighter spacing fits more beside the notch", symbol: "arrow.left.and.right") {
                HStack(spacing: 6) {
                    if spacingBusy { ProgressView().controlSize(.small) }
                    AOMSegmented("Spacing", selection: Binding(get: { spacing }, set: { changeSpacing($0) })) {
                        ForEach(SystemToolsModel.MenuBarSpacing.allCases, id: \.self) { choice in
                            Text(choice.title.components(separatedBy: " — ").first ?? choice.title).tag(choice)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(spacingBusy)
                }
            }
        }
        AOMSection("Displays") {
            AOMSettingRow("Show all menu bar items when the active screen is wider than", symbol: "display") {
                AOMPopUp("Wider than", selection: wide.binding) {
                    Text("Off").tag(0.0)
                    Text("1920 pt").tag(1920.0)
                    Text("2560 pt").tag(2560.0)
                    Text("3008 pt").tag(3008.0)
                    Text("3440 pt").tag(3440.0)
                }
                .labelsHidden().fixedSize()
            }
        }
        .disabled(!on)
        .onReceive(defaultsChanged) { _ in
            for pref in [click, scroll, hover, bar] { pref.sync() }
            rehide.sync(); icon.sync(); wide.sync(); hoverShow.sync(); hoverHide.sync()
        }
    }

    private func seconds(_ value: Binding<Double>, _ choices: [Double]) -> some View {
        AOMPopUp("Seconds", selection: value, choices, id: \.self) { Text($0 == 0 ? "None" : "\($0.formatted()) s").tag($0) }
        .labelsHidden().fixedSize()
    }

    private func changeSpacing(_ choice: SystemToolsModel.MenuBarSpacing) {
        guard !spacingBusy else { return }
        let previous = spacing
        spacing = choice
        spacingBusy = true
        spacingMessage = nil
        DispatchQueue.global(qos: .utility).async {
            let outcome = choice.apply(to: .live)
            let saved = outcome == .applied
            // macOS 27 hosts system items in MenuBarAgent (Gemini 7.9).
            let restarted = saved ? AOMSystemRestarter.restart().count : 0
            DispatchQueue.main.async {
                spacingBusy = false
                switch outcome {
                case .applied: spacingMessage = restarted >= 2 ? "Applied." : "Saved; any remaining icons update at next login."
                case .putBack: spacing = previous; spacingMessage = "Spacing failed; original values were restored."
                case .unconfirmed: spacing = previous; spacingMessage = "Spacing failed, and the original values couldn't be confirmed. Choose again."
                }
                // MenuBarAgent restarted: ask macOS again for the hiding (Gemini 7.10).
                if saved { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MenuBarNativeHiding.shared.renewHold() } }
            }
        }
    }
}

// MARK: - Bar

struct MenuBarBarPane: View {
    @ObservedObject private var shelf = AOMMenuShelfController.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared
    private let bar = Pref(read: { MenuBarHider.revealMode == .bar }, write: { MenuBarHider.revealMode = $0 ? .bar : .menuBar })
    private let atMouse = Pref(read: { MenuBarPrefs.barAtMouse }, write: { MenuBarPrefs.barAtMouse = $0 })
    private let autohide = Pref(read: { MenuBarPrefs.barAutohide }, write: { MenuBarPrefs.barAutohide = $0 })
    private let leave = Pref(read: { MenuBarPrefs.barLeaveDelay }, write: { MenuBarPrefs.barLeaveDelay = $0 })

    private var accessible: Bool { AOMPermissionCache.accessibilityTrusted }

    var body: some View {
        AOMSection("Bar", detail: "Your hidden icons in a bar below the menu bar", padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Spacer()
                    MenuBarBarPreview()
                    Spacer()
                }
                .padding(.vertical, 18)
                .background(LinearGradient(colors: [Color(red: 0.16, green: 0.38, blue: 0.68).opacity(0.35), .clear],
                                           startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                Text("Click an icon in the Bar to open its menu: AOM brings that icon back into the menu bar for a moment, clicks it, and hides it again when you're done. ← → choose, ↩ opens, 1–9 open the first nine.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open the Bar") { MenuBarStripController.shared.show() }.controlSize(.small)
                    Button("Search Icons…") { shelf.show() }.controlSize(.small)
                }
            }
        }
        AOMSection("Behaviour") {
            Group {
                AOMToggleRow("Show hidden icons in the Bar", detail: "Instead of swapping them into the menu bar (also in General)",
                             symbol: "menubar.dock.rectangle", isOn: bar.binding)
                AOMToggleRow("Show the Bar at the mouse", detail: "Otherwise under the hide arrow", symbol: "cursorarrow", isOn: atMouse.binding)
                AOMToggleRow("Hide the Bar when your pointer leaves it", symbol: "rectangle.portrait.and.arrow.right", isOn: autohide.binding)
                AOMSettingRow("After", symbol: "timer", indent: true) {
                    AOMPopUp("After", selection: leave.binding, [0.5, 1, 2, 3, 5], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                    .labelsHidden().fixedSize()
                }
                .disabled(!autohide.binding.wrappedValue)
            }
            .disabled(!modules.isOn(.menuBarHider))
            // 9.3.1: it opens the Bar (since 7.9), and does with hiding off
            // too, where it couldn't be turned off here.
            AOMToggleRow("Open the Bar at the top center",
                         detail: accessible ? "When the pointer rests there" : "Needs Accessibility, to read the icons",
                         symbol: "arrow.up.to.line", isOn: $shelf.hoverEnabled)
                .disabled(!accessible)
        }
        .onReceive(defaultsChanged) { _ in
            bar.sync(); atMouse.sync(); autohide.sync(); leave.sync()
        }
    }
}

// MARK: - Hotkeys

struct MenuBarHotkeysPane: View {
    @ObservedObject private var store = PaletteHotkeyStore.shared
    @ObservedObject private var model = MenuBarLayoutModel.shared
    @State private var recording: String?
    @State private var monitor: Any?
    @State private var problem: String?
    @State private var pendingActivation: [String: MenuBarHotkeys.Activation] = [:]
    @State private var adding: [String] = []

    var body: some View {
        AOMSection("Hotkeys", footer: problem) {
            ForEach(MenuBarHotkeys.Action.allCases) { action in
                AOMSettingRow(action.title + ":", detail: action.detail, symbol: action.symbol) {
                    recorder(action.itemID, title: action.title).frame(width: 262)
                }
            }
        }
        AOMSection("Menu Bar Item Hotkeys", detail: "A key that shows an icon and clicks it", padding: 0) {
            itemTable
        }
        .onDisappear { stopRecording() }
        // Recording suspends every AOM key; never leave them off when AOM goes to the back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stopRecording() }
    }

    private var itemBindings: [PaletteHotkey] {
        store.bindings.filter { MenuBarHotkeys.parseItem($0.itemID) != nil }.sorted { $0.title < $1.title }
    }

    private var itemTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Menu Bar Item").frame(maxWidth: .infinity, alignment: .leading)
                Text("Hot Key").frame(width: 262, alignment: .leading)
                Text("Activation").frame(width: 210, alignment: .leading)
                Color.clear.frame(width: 24)
            }
            .font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
            .padding(.horizontal, 12).padding(.vertical, 7)
            ForEach(itemBindings) { binding in
                if let parsed = MenuBarHotkeys.parseItem(binding.itemID) { row(binding, parsed) }
            }
            ForEach(adding, id: \.self) { key in pendingRow(key) }
            HStack {
                Menu {
                    let entries = model.items.filter { $0.item.pid != ProcessInfo.processInfo.processIdentifier }
                    if entries.isEmpty {
                        Text(AOMPermissionCache.accessibilityTrusted ? "No icons read yet. Open Layout to read them." : "Allow Accessibility to list the icons")
                    }
                    ForEach(entries) { entry in
                        Button(entry.item.displayName + " — " + entry.item.ownerName) {
                            guard !adding.contains(entry.imageKey) else { return }
                            pendingActivation[entry.imageKey] = nil
                            adding.append(entry.imageKey)
                        }
                    }
                } label: { Label("Add menu bar item hot key", systemImage: "plus") }
                .fixedSize()
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .overlay(alignment: .top) { Rectangle().fill(AOMColor.hairline).frame(height: 0.5) }
        }
        .onAppear { if model.lastRefresh == nil, AXIsProcessTrusted() { model.refresh(quietly: true, reveal: false, onlyMissingPictures: true) } }
    }

    private func entry(for key: String) -> MenuBarLayoutItem? {
        model.items.first { $0.imageKey == key || $0.item.stableKey == key }
    }

    private func itemLabel(_ key: String, fallback: String) -> some View {
        let item = entry(for: key)
        return HStack(spacing: AOMSpace.x2) {
            if let item {
                let artwork = model.artwork
                ZStack {
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).fill(artwork.background)
                    artwork.picture(item, height: 14)
                }
                .frame(width: 34, height: 22)
            }
            Text(item?.item.displayName ?? fallback).font(AOMFont.callout).lineLimit(1)
                .help(item?.item.displayName ?? fallback)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ binding: PaletteHotkey, _ parsed: (activation: MenuBarHotkeys.Activation, key: String)) -> some View {
        itemRow(key: parsed.key, title: binding.title, id: binding.itemID, activation: parsed.activation,
                choose: { change(binding, to: $0, key: parsed.key) }, remove: { store.remove(binding.itemID) })
    }

    /// A new row before its key is recorded.
    private func pendingRow(_ key: String) -> some View {
        // A click of its own when the icon has a key already (9.3.1): the new
        // row stood for that key and showed it a second time.
        let activation = pendingActivation[key] ?? MenuBarHotkeys.Activation.allCases.first { !isTaken($0, key: key) } ?? .leftClick
        return itemRow(key: key, title: entry(for: key)?.item.displayName ?? key,
                       id: MenuBarHotkeys.itemID(key, activation: activation), activation: activation,
                       choose: { if refuseTaken($0, key: key) { return }; pendingActivation[key] = $0 }, remove: { adding.removeAll { $0 == key } },
                       saved: { adding.removeAll { $0 == key } })
    }

    private func itemRow(key: String, title: String, id: String, activation: MenuBarHotkeys.Activation,
                         choose: @escaping (MenuBarHotkeys.Activation) -> Void, remove: @escaping () -> Void,
                         saved: (() -> Void)? = nil) -> some View {
        HStack {
            itemLabel(key, fallback: title)
            recorder(id, title: title, saved: saved).frame(width: 262)
            AOMPopUp("Activation", selection: Binding(get: { activation }, set: { endRecording(id); choose($0) }), fills: true) {
                ForEach(MenuBarHotkeys.Activation.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 210)
            Button { endRecording(id); remove() } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).frame(width: 24)
                .help("Delete menu bar item hot key")
                .accessibilityLabel("Delete the hot key for \(title)")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(AOMColor.hairline).frame(height: 0.5) }
    }

    /// 9.3.1: a row that goes, or becomes another key's, while it listens
    /// takes the listening with it. The next key pressed was kept for the
    /// row that was no longer there, and until then none of AOM's worked.
    private func endRecording(_ id: String) {
        if recording == id { stopRecording() }
    }

    private func isTaken(_ activation: MenuBarHotkeys.Activation, key: String) -> Bool {
        store.binding(for: MenuBarHotkeys.itemID(key, activation: activation)) != nil
    }

    /// An icon has one key for each way to click it; choosing a way that has
    /// one already lost that key without a word (9.3.1).
    private func refuseTaken(_ activation: MenuBarHotkeys.Activation, key: String) -> Bool {
        guard let other = store.binding(for: MenuBarHotkeys.itemID(key, activation: activation)) else { return false }
        problem = "“\(other.title)” has \(other.shortcut.displayString) for \(activation.title) already. Delete that one first."
        return true
    }

    /// Changing how an item is clicked keeps its key under a new id.
    private func change(_ binding: PaletteHotkey, to activation: MenuBarHotkeys.Activation, key: String) {
        guard MenuBarHotkeys.itemID(key, activation: activation) != binding.itemID, !refuseTaken(activation, key: key) else { return }
        problem = nil
        let shortcut = binding.shortcut
        store.remove(binding.itemID)
        do { try store.set(shortcut, for: MenuBarHotkeys.itemID(key, activation: activation), title: binding.title) }
        catch {
            // Put the old key back rather than lose it (Gemini 7.10).
            _ = try? store.set(shortcut, for: binding.itemID, title: binding.title)
            problem = error.localizedDescription
        }
    }

    private func recorder(_ id: String, title: String, saved: (() -> Void)? = nil) -> some View {
        AOMShortcutRecorderField(shortcut: store.binding(for: id)?.shortcut, recording: recording == id,
                                 start: { startRecording(id, title: title, saved: saved) },
                                 stop: { stopRecording() },
                                 clear: { store.remove(id) })
    }

    private func startRecording(_ id: String, title: String, saved: (() -> Void)?) {
        stopRecording()
        recording = id
        problem = nil
        store.suspend()
        KeyboardMonitor.beginShortcutRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 { stopRecording(); return nil }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let shortcut = KeyboardShortcut(keyCode: event.keyCode, modifiers: flags)
            if let refusal = shortcut.typingRefusal { problem = refusal; return nil }
            stopRecording()
            do {
                try store.set(shortcut, for: id, title: title)
                saved?()
            } catch {
                problem = "\(shortcut.displayString): \(error.localizedDescription)"
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if recording != nil {
            KeyboardMonitor.endShortcutRecording()
            store.resume()
        }
        monitor = nil
        recording = nil
    }
}

// MARK: - Advanced

struct MenuBarAdvancedPane: View {
    @ObservedObject private var modules = AOMModuleSwitches.shared
    private let commandDrag = Pref(read: { MenuBarPrefs.commandDragShowsAll }, write: { MenuBarPrefs.commandDragShowsAll = $0; MenuBarTriggers.shared.reconfigure() })
    private let noRoom = Pref(read: { MenuBarPrefs.barWhenNoRoom }, write: { MenuBarPrefs.barWhenNoRoom = $0 })
    private let temporary = Pref(read: { MenuBarPrefs.temporaryShowSeconds }, write: { MenuBarPrefs.temporaryShowSeconds = $0 })
    private let always = Pref(read: { MenuBarHider.alwaysSectionOn }, write: { MenuBarHider.shared.setAlwaysSection($0) })
    @State private var confirmReset = false

    var body: some View {
        AOMSection("Advanced") {
            AOMToggleRow("When ⌘+dragging menu bar items, show all sections", detail: "So any icon can be put in place", symbol: "command",
                         isOn: commandDrag.binding)
            AOMToggleRow("Show hidden icons in the Bar when there isn't room for them",
                         detail: "The menu bar can't fit them beside the notch or the app's menus", symbol: "rectangle.compress.vertical",
                         isOn: noRoom.binding)
            AOMSettingRow("Delay before hiding temporarily shown menu bar items from the Bar", symbol: "hourglass") {
                AOMPopUp("Delay", selection: temporary.binding, [2.0, 5, 10, 15, 30, 60], id: \.self) { Text("\(Int($0)) Seconds").tag($0) }
                .labelsHidden().fixedSize()
            }
            if !MenuBarHider.shared.native {
                AOMToggleRow("Always-hidden divider", detail: "Older macOS: a second divider for the Always Hidden section", symbol: "lock",
                             isOn: always.binding)
            }
        }
        .disabled(!modules.isOn(.menuBarHider))
        .onReceive(defaultsChanged) { _ in
            commandDrag.sync(); noRoom.sync(); temporary.sync(); always.sync()
        }
        AOMSection("Hiding Method") {
            AOMSettingRow(MenuBarNativeHiding.isAvailable ? "macOS menu bar restriction" : "Divider",
                          detail: MenuBarNativeHiding.isAvailable
                            ? "macOS 27 hides every app not on AOM's list and keeps its own icons; an app's icons hide together"
                            : (ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
                               ? "Move All of MacOS to /Applications to use macOS's own hiding"
                               : "Icons left of AOM's divider are pushed off the menu bar"),
                          symbol: "gearshape.2") {
                Image(systemName: MenuBarNativeHiding.isAvailable ? "checkmark.seal.fill" : "info.circle")
                    .foregroundStyle(MenuBarNativeHiding.isAvailable ? AOMColor.successText : AOMColor.textTertiary)
            }
            AOMSettingRow("Reset menu bar layout", detail: "Every app back to Shown; presets stay", symbol: "arrow.counterclockwise") {
                Button("Restore Defaults…") { confirmReset = true }.controlSize(.small)
            }
            AOMSettingRow("Setup guide", detail: "Permissions and how to show hidden icons", symbol: "questionmark.circle") {
                Button("Show") { NotificationCenter.default.post(name: .aomMenuBarSetup, object: nil) }.controlSize(.small)
            }
        }
        .confirmationDialog("Show every app's icons again?", isPresented: $confirmReset) {
            Button("Show Every App's Icons", role: .destructive) {
                // An applied preset is let go too, or removing it later would
                // bring the old layout back (Gemini 7.10).
                UserDefaults.standard.removeObject(forKey: MenuBarPresets.appliedKey)
                UserDefaults.standard.removeObject(forKey: MenuBarPresets.baseKey)
                MenuBarSectionStore.replaceAll([:])
                MenuBarLayoutModel.shared.reloadSections()
                MenuBarHider.shared.reapply()
            }
        } message: {
            Text("All apps go back to Shown. Your presets are kept.")
        }
    }
}

// MARK: - Weather and AOM's menu (AOM's own panes)

struct MenuBarWeatherPane: View {
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @ObservedObject private var weather = MenuBarWeather.shared

    var body: some View {
        AOMSection("Weather", detail: "Open-Meteo · no location permission", padding: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Show in menu bar", isOn: Binding(get: { modules.isOn(.weather) }, set: { modules.set(.weather, on: $0) }))
                        .toggleStyle(.switch)
                    // 7.24 (Stats' combined modules): one icon fewer in the bar.
                    Toggle("Inside AOM's icon", isOn: Binding(get: { MenuBarWeather.showsInAOMIcon },
                                                              set: { weather.setShowsInAOMIcon($0) }))
                        .toggleStyle(.switch)
                        .disabled(!modules.isOn(.weather))
                        .help("Shows the weather beside AOM's icon instead of as an icon of its own")
                    Toggle("Show in Today and the panel", isOn: $weather.showsInToday)
                        .toggleStyle(.switch)
                        .help("Off, and with the menu bar's weather off too, nothing is asked of Open-Meteo")
                    HStack(spacing: 8) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(AOMColor.textSecondary)
                        Text(weather.city?.name ?? "No city").font(AOMFont.body.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Button(weather.city == nil ? "Choose…" : "Change…") { MenuBarWeather.openCityPicker() }.controlSize(.small)
                    }
                    AOMSegmented("Units", selection: $weather.unit) {
                        Text("°C").tag(MenuBarWeather.Unit.celsius)
                        Text("°F").tag(MenuBarWeather.Unit.fahrenheit)
                    }
                    HStack {
                        Button("Refresh") { weather.refresh(force: true) }
                            .controlSize(.small)
                            .disabled(weather.city == nil || !(modules.isOn(.weather) || weather.showsInToday))
                        if let issue = weather.problem {
                            Text(issue.message).font(AOMFont.caption).foregroundStyle(AOMColor.warningText).lineLimit(1)
                                .help(issue.message)
                        }
                    }
                }
                .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                WeatherMenuCard(city: weather.city, reading: weather.current, problem: weather.problem)
                    .background(AOMColor.overlaySurface, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                    .accessibilityLabel("Weather menu preview")
            }
        }
        AOMSection("Beside the Icon", detail: "Tick what the menu bar shows; ↑↓ sets the order", padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                // The same formatter as the menu bar itself.
                HStack(spacing: 6) {
                    Text("Menu bar").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    HStack(spacing: 5) {
                        Image(systemName: weather.current.map { MenuBarWeather.symbol(code: $0.code, isDay: $0.isDay) } ?? "cloud.sun")
                        Text(previewLine.isEmpty ? "(icon only)" : previewLine).monospacedDigit()
                    }
                    .font(AOMFont.body.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                    .help(MenuBarWeather.line(previewReading, fields: weather.fields).full)
                    // No reading yet: the line shows sample values, and says so (review 7.11).
                    if weather.current == nil {
                        Text("Sample values").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
                // Those that show, in their order; then the others, which have none.
                AOMReorderStack(items: orderedFields.map(FieldRow.init), spacing: 8, canMove: { weather.fields.contains($0.id) },
                                name: { $0.id.title }, move: { weather.fields = AOMReorderPlan.moved(weather.fields, from: $0, to: $1) }) { row, _, handle in
                    let field = row.id, index = weather.fields.firstIndex(of: field)
                    HStack(spacing: 8) {
                        handle
                        Toggle(field.title, isOn: Binding(get: { index != nil }, set: { on in
                            if on { if !weather.fields.contains(field) { weather.fields.append(field) } }
                            else { weather.fields.removeAll { $0 == field } }
                        }))
                        .toggleStyle(.checkbox)
                        Spacer()
                    }
                    .aomActionMenu(ring: AOMRadius.well) { handle.actions }
                }
                Text("Untick everything for the icon alone. A long line drops its last items first; the tooltip and the weather menu show all of it.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
    }

    /// Ticked fields in their order, then the others.
    private var orderedFields: [MenuBarWeather.Field] {
        weather.fields + MenuBarWeather.Field.allCases.filter { !weather.fields.contains($0) }
    }

    /// The live reading, or Seoul's sample when there is none yet.
    private var previewReading: WeatherReading? {
        weather.current ?? WeatherReading(cityID: 0, temperature: 12, feelsLike: 10, code: 3, isDay: true, low: 7, high: 15,
                                          rainChance: 30, fetchedAt: Date(), unit: .celsius, humidity: 64, windSpeed: 11)
            .converted(to: weather.unit)
    }

    private var previewLine: String { MenuBarWeather.line(previewReading, fields: weather.fields).text }

    private struct FieldRow: Identifiable { let id: MenuBarWeather.Field }
}

struct MenuBarAOMMenuPane: View {
    @ObservedObject private var menuStore = AOMStatusMenuStore.shared
    private let liveStatus = Pref(read: { AOMMenuBarStatus.showsLive }, write: { AOMMenuBarStatus.showsLive = $0 })
    private let pinned = Pref(read: { MainActor.assumeIsolated { AOMMenuBarStatus.pinned } },
                              write: { choice in MainActor.assumeIsolated { AOMMenuBarStatus.setPinned(choice) } })

    @ObservedObject private var workspace = AOMWorkspaceLayout.shared
    @State private var running = false

    var body: some View {
        AOMSection("Quick Actions", detail: panelSummary, padding: AOMSpace.cardPadding) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: AOMSpace.x5) {
                    panelPreview.frame(width: 336)
                    editActions.frame(minWidth: 206, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    panelPreview
                    editActions
                }
            }
        }
        // 7.42.2 (7.42.1 menu bar report): one running state and one chosen
        // value beside AOM's icon; idle, the icon alone.
        AOMSection("Beside AOM's Icon") {
            AOMToggleRow("Show live status", detail: "One active item at a time. Separate icons aren't repeated.",
                         symbol: "dot.radiowaves.left.and.right",
                         help: "Priority: recording, muted microphone, paused gestures, next meeting, then timed Keep Awake.",
                         isOn: liveStatus.binding)
            AOMSettingRow("Pinned value", detail: "Stays beside the icon even when nothing is running.",
                          symbol: "pin", help: "Choosing Weather also turns on Inside AOM's Icon in Weather.") {
                AOMPopUp("Pinned value", selection: pinned.binding, AOMMenuBarStatus.Pinned.allCases) { Text($0.title).tag($0) }
                .labelsHidden().fixedSize()
            }
        }
        .onReceive(defaultsChanged) { _ in liveStatus.sync(); pinned.sync() }
        PanelIconsSection()
        MenuBarTokensSection()
        IslandSettingsSection()
    }

    /// Same ordered command IDs and rule as the live panel's Tools page.
    /// No command closures are attached to this settings preview.
    private var panelPreview: some View {
        let index = AOMMenuCommandCatalog.index(editing: true)
        let ids = AOMStatusMenuStore.resolvedIDs(custom: menuStore.layout.panel,
            workspace: workspace.visibleQuickActions.map(\.layoutID))
        let plan = AOMPanelPreviewPlan(ids: ids.filter { index[$0] != nil },
                                       columns: menuStore.layout.effectivePanelColumns, running: running)
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSegmented("Preview", selection: $running) {
                Text("Idle").tag(false)
                Text("Keep Awake").tag(true)
            }
            .controlSize(.small)
            if running {
                Label("Keep Awake has its own session row", systemImage: "cup.and.saucer")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            if plan.ids.isEmpty {
                Text("Use Edit Panel to add a quick action.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1),
                                         count: plan.columns), spacing: AOMSpace.x1) {
                    ForEach(plan.ids, id: \.self) { id in
                        if let command = index[id] {
                            AOMPanelCommandKey(title: AOMMenuBarPanel.shortTitle(command), symbol: command.symbol)
                                .help(AOMMenuBarPanel.actionDescription(command))
                                .accessibilityLabel(AOMMenuBarPanel.actionDescription(command))
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Quick actions preview")
            }
            if let note = plan.note {
                Text(note).aomText(AOMFont.caption, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if PresetManager.isUIPreview {
                AOMPreviewLayoutReport.note("Menu Bar Customization", [
                    "columns": plan.columns, "slots": plan.ids.count, "tiles": plan.tiled
                ])
            }
        }
        #endif
    }

    private var editActions: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Click").font(AOMFont.body.weight(.medium))
            Text("Choose the actions, order and row size.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            Button("Edit Panel…") { AOMMenuEditorNavigation.open(target: .panel) }
                .aomPrimaryButton()
            Text("Right-click").font(AOMFont.body.weight(.medium))
                .padding(.top, AOMSpace.x1)
            Text(menuStore.layout.menu == nil ? "Standard commands" : "Custom commands and groups")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            Button("Edit Menu…") { AOMMenuEditorNavigation.open(target: .menu) }
        }
    }

    private var panelSummary: String {
        let columns = AOMPanelCommands.columns(menuStore.layout.effectivePanelColumns)
        let source = menuStore.layout.panel == nil ? "The default and Today's quick actions" : "Custom quick actions"
        return "\(source), \(columns) per row"
    }
}

/// 7.61: scripts as menu bar items (`MenuBarScripts`). Each one asks once,
/// and again after an edit, before it runs.
struct MenuBarScriptsPane: View {
    @ObservedObject private var scripts = MenuBarScripts.shared
    @State private var approving: MenuBarScripts.Approval?
    @State private var problem: String?

    var body: some View {
        AOMSection("Menu Bar Scripts", detail: "Approved SwiftBar and xbar-style scripts",
                   footer: "“cpu.10s.sh” runs every ten seconds (ms, s, m, h or d); a name without one runs when it loads and on Refresh. "
                       + "Streamable plugins finish each update with ~~~ before AOM shows it. The first line is the title; the lines after --- are the menu.") {
            AOMToggleRow("Run scripts in the menu bar", detail: "Each approved script in the folder becomes an item", symbol: "terminal",
                         isOn: Binding(get: { scripts.isEnabled }, set: { scripts.setEnabled($0) }))
            AOMSettingRow("Folder", detail: problem ?? (scripts.isEnabled && scripts.scripts.isEmpty ? "No scripts yet · " : "")
                              + (MenuBarScripts.folder.path as NSString).abbreviatingWithTildeInPath, symbol: "folder") {
                Button("New Example") {
                    do {
                        let example = try scripts.createExample()
                        problem = nil
                        NSWorkspace.shared.activateFileViewerSelecting([example])
                    } catch { problem = "Not created: \(error.localizedDescription)" }
                }
                Button("Open") {
                    try? FileManager.default.createDirectory(at: MenuBarScripts.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(MenuBarScripts.folder)
                }
            }
            ForEach(scripts.scripts) { script in
                AOMSettingRow(script.name, detail: detail(script), symbol: "doc.text") {
                    switch scripts.statuses[script.id] ?? .needsApproval {
                    case .needsApproval: Button("Approve…") { review(script) }
                    case .changed: Button("Approve Again…") { review(script) }
                    case .finished, .failed:
                        Button("Refresh") { scripts.run(script) }
                        Button("Revoke") { scripts.revoke(script) }
                            .help("Takes it out of the menu bar. It asks before it runs again.")
                    default:
                        Button("Stop") { scripts.revoke(script) }
                            .help("Takes it out of the menu bar. It asks before it runs again.")
                    }
                }
            }
        }
        .confirmationDialog(approving.map { "Run “\($0.script.name)” in the menu bar?" } ?? "",
                            isPresented: Binding(get: { approving != nil }, set: { if !$0 { approving = nil } }),
                            titleVisibility: .visible, presenting: approving) { review in
            Button("Run in Menu Bar") { scripts.approve(review) }
            Button("Cancel", role: .cancel) {}
        } message: { review in
            Text("\((review.script.url.path as NSString).abbreviatingWithTildeInPath) runs as you, with access to your files and the network, "
                 + "and so do the commands in its menu. AOM asks again if the script changes."
                 + (review.script.isStreamable ? " This script can keep running in the background for up to seven days." : ""))
        }
    }

    /// A script that can't be read has nothing to approve, and says so: the
    /// button did nothing (9.3.1).
    private func review(_ script: MenuBarScripts.Script) {
        approving = scripts.approval(for: script)
        problem = approving == nil ? "“\(script.url.lastPathComponent)” can't be read. Check its permissions." : nil
    }

    private static let interval: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        return formatter
    }()

    private func detail(_ script: MenuBarScripts.Script) -> String {
        let cadence = script.isStreamable ? "Streams until stopped" : (script.interval.map {
            "Every " + (Self.interval.string(from: $0) ?? "\(Int($0)) seconds")
        } ?? "On load and on Refresh")
        switch scripts.statuses[script.id] ?? .needsApproval {
        case .needsApproval: return "Not approved · \(cadence)"
        case .changed: return "Changed since it was approved · \(cadence)"
        case .running: return "Running… · \(cadence)"
        case .shown: return "In the menu bar · \(cadence)"
        case .finished: return "Finished · Refresh to run again"
        case .failed(let reason): return "Failed: \(reason)"
        }
    }
}

/// 8.18 (spec UI 2 and U04; Dot's token editor): which tokens join the
/// line beside AOM's icon, and the D-days pinned from the launcher.
struct MenuBarTokensSection: View {
    @State private var tokens = MenuBarTokens.enabled
    @State private var pins = MenuBarDDays.pins

    var body: some View {
        AOMSection("Tokens", detail: tokens.isEmpty ? "Off" : nil,
                   help: "Each token shows only while it has something to say. When the line is too long, the next event folds first, then a D-day; the live state and the pinned value stay.") {
            ForEach(MenuBarToken.allCases) { token in
                AOMToggleRow(token.title, detail: detail(token), symbol: token.symbol,
                             isOn: Binding(get: { tokens.contains(token) }, set: { MenuBarTokens.set(token, on: $0); reload() }))
                if token == .agentLimits, tokens.contains(.agentLimits) {
                    AOMSettingRow("Connections", detail: Self.connections(), indent: true) {
                        Button("Manage…") { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
                            .controlSize(.small)
                            .accessibilityLabel("Manage the Agent Limits connections")
                    }
                }
                if token == .desktop {
                    AOMExtraOptions(.desktopNumber) {
                        AOMSettingRow("Go there without the slide", detail: "An experiment; macOS’s own way takes over where it fails", indent: true) {
                            AOMStoredSwitch(title: "Go there without the slide", key: DesktopNumber.instantKey, usual: false)
                        }
                    }
                }
            }
            ForEach(DDayPin.active(pins, now: Date())) { pin in
                AOMSettingRow(pin.text(now: Date()), detail: pin.day.formatted(date: .complete, time: .omitted),
                              symbol: "flag.checkered", indent: true) {
                    Button("Remove") { MenuBarDDays.remove(pin.id); reload() }
                        .controlSize(.small)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AOMCombinedStatus.didChange)) { _ in reload() }
    }

    /// Which of the agents tell their limits, and which need a sign-in.
    private static func connections() -> String {
        let monitor = AgentLimitsMonitor.shared, cells = monitor.cells(now: Date())
        guard AOMExtras.isOn(.agentLimits) else { return "Agent Limits is off in Settings › AI" }
        let read = cells.filter { $0.percent != nil }.map(\.agent.name), waiting = cells.filter(\.canSetUp).map(\.agent.name)
        let parts = [read.isEmpty ? nil : "\(read.formatted()) connected", waiting.isEmpty ? nil : "\(waiting.formatted()) to set up"].compactMap { $0 }
        return parts.isEmpty ? "Claude Code, Codex and Antigravity" : parts.joined(separator: "; ")
    }

    private func detail(_ token: MenuBarToken) -> String {
        switch token {
        case .nextEvent: AOMModuleSwitches.shared.isOn(.meetingAlerts) ? token.detail : "\(token.detail); needs Meeting Alerts on"
        case .dday: pins.isEmpty ? "Pin one from the launcher: type “d-day 2027-01-01”, then ⌘K" : token.detail
        case .agentLimits: token.detail
        case .desktop: tokens.contains(.desktop) ? "Right-click AOM’s icon for the others" : token.detail
        case .focus: token.detail
        }
    }

    private func reload() {
        tokens = MenuBarTokens.enabled
        pins = MenuBarDDays.pins
    }
}

/// 9.0-c (redesign spec, "메뉴 바"): the panel's three pages and which of
/// them have their own icon. Now is AOM's icon; System and Tools are off
/// until turned on here, and stay a tap away at the top of the panel.
struct PanelIconsSection: View {
    @State private var icons = AOMPanelIcons.load()

    var body: some View {
        AOMSection("Menu Bar Icons", detail: "\(icons.icons.count) of 3",
                   help: "AOM's icon opens the Now page: a quick entry field, the next three things and today's ribbon. System and Tools can have their own icons; without them, the buttons at the top of the panel open those pages.") {
            ForEach([AOMPanelPage.system, .tools]) { page in
                AOMToggleRow("\(page.title) icon", detail: page == .system ? "CPU, memory, disk, battery and network"
                                : "Tiles you resize and reorder", symbol: page.symbol,
                             isOn: Binding(get: { icons.has(page) }, set: { on in
                                 if on { icons.separate.insert(page) } else { icons.separate.remove(page) }
                                 icons.save()
                                 AppDelegate.current?.syncPageIcons()
                             }))
            }
        }
    }
}

/// 9.0-b (redesign spec, "하나의 섬"): the island at the notch, the
/// separate HUD windows it replaces, and the coding agents' hooks.
struct IslandSettingsSection: View {
    @State private var stripOn = AOMIslandController.isEnabled
    @State private var separateHUD = AOMIslandController.separateHUD
    @State private var agentsOn = AgentAlerts.isEnabled
    @State private var copied: String?

    var body: some View {
        AOMSection("Island", detail: stripOn ? nil : "Off",
                   help: "One black island grows from the notch (a capsule under the menu bar on a display without one) for what runs now — a coding agent waiting, a recording, a class within ten minutes, a Focus round, a Paste Runbook — and for 1.6 s when AOM changes the volume or brightness, snaps a window, copies or takes a capture. What failed, or has more to say, keeps its own window. Point at the notch to open the island, or click it. Menu bar items beside the notch stay clickable. Screenshots and recordings never show it.") {
            AOMToggleRow("Show the island", detail: "Hidden while nothing runs", symbol: "capsule.fill",
                         isOn: Binding(get: { stripOn }, set: { AOMIslandController.isEnabled = $0; stripOn = $0 }))
            AOMToggleRow("Separate HUD windows", detail: "Volume, snap and copy in their own window too",
                         symbol: "rectangle.on.rectangle", indent: true,
                         isOn: Binding(get: { separateHUD || !stripOn },
                                       set: { AOMIslandController.separateHUD = $0; separateHUD = $0 }))
                .disabled(!stripOn)
            AOMToggleRow("Coding agent alerts", detail: "Claude Code and Codex say when they wait or finish",
                         symbol: "hand.raised", indent: true,
                         isOn: Binding(get: { agentsOn }, set: { AgentAlerts.isEnabled = $0; agentsOn = $0 }))
                .disabled(!stripOn)
            if stripOn, agentsOn {
                snippet("Claude Code", where: "Add to ~/.claude/settings.json", text: AgentAlerts.claudeHooks())
                snippet("Codex", where: "Add to ~/.codex/config.toml", text: AgentAlerts.codexNotify())
            }
            // 9.4: what they left behind.
            AOMSettingRow("Repositories", detail: "What agents and you haven’t committed or pushed", symbol: "arrow.triangle.branch") {
                Button("Open Repositories") { AOMFileToolsLauncher.repositories() }.controlSize(.small)
            }
        }
    }

    private func snippet(_ name: String, where place: String, text: String) -> some View {
        AOMSettingRow(name, detail: place, symbol: "terminal", indent: true,
                      help: "The hook passes only the agent's state and its process number; AOM reads the terminal tab and folder from the process. Clicking the line brings that tab forward.") {
            Button(copied == name ? "Copied" : "Copy Hook") {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(text, forType: .string)
                copied = name
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if copied == name { copied = nil } }
            }
            .controlSize(.small)
        }
    }
}
