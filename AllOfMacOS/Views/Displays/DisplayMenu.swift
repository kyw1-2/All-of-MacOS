import AOMCore
import AppKit
import SwiftUI

/// Always-available display control in the menu bar, following BetterDisplay's
/// app menu: one section per display, each carrying its own brightness and
/// resolution sliders, a High Resolution toggle, and the mode submenus.
///
/// This is deliberately not an action. Brightness and resolution are settings
/// reached for directly, not gestures bound once and forgotten, so they live in
/// the status menu rather than the action list.
///
/// The menu is filled each time it opens, so it always reflects the displays
/// connected right now and the modes they currently offer. Nothing here is
/// cached between opens.
@MainActor
enum DisplayMenu {

    static func present(_ target: DisplayTarget? = nil) {
        guard let root = build(for: target), let menu = root.submenu else { NSSound.beep(); return }
        root.submenu = nil
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// The display section for the status menu, or nil when no display can be
    /// controlled, so the menu can omit the section entirely. 9.2 (re-review
    /// 05-5): every right-click on AOM's icon read every display's modes nine
    /// times for a submenu most of those clicks never open.
    static func build(for target: DisplayTarget? = nil) -> NSMenuItem? {
        guard !displays(target).shown.isEmpty else { return nil }
        let section = NSMenuItem(title: "Displays", action: nil, keyEquivalent: "")
        section.submenu = AOMOpeningMenu(title: "Displays") { menu in
            DisplayControlService.readingModesOnce { fill(menu, for: target) }
        }
        section.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)
        return section
    }

    private static func displays(_ target: DisplayTarget?) -> (shown: [DisplayTarget], multiple: Bool) {
        let inventory = DisplayControlService.displays()
        guard let target else { return (inventory, inventory.count > 1) }
        return (inventory.filter { target.id == $0.id && target.displayID == $0.displayID }, inventory.count > 1)
    }

    private static func fill(_ submenu: NSMenu, for target: DisplayTarget?) {
        let (displays, multipleDisplays) = Self.displays(target)

        if target == nil, DisplayPreview.shared.source != nil {
            let title = DisplayPreview.shared.ready ? "Stop Display Preview" : "Cancel Display Preview"
            let stop = NSMenuItem(title: title, action: #selector(DisplayPreview.stopFromMenu(_:)), keyEquivalent: "")
            stop.target = DisplayPreview.shared
            submenu.addItem(stop)
            submenu.addItem(.separator())
        } else if target == nil, let issue = DisplayPreview.shared.issue {
            let warning = NSMenuItem(title: "Last preview stopped", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            warning.toolTip = issue
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            submenu.addItem(warning)
            submenu.addItem(.separator())
        }

        if target == nil, multipleDisplays {
            let all = AOMAllBrightness.shared
            all.read()
            if all.count > 1, let level = all.level {
                let item = NSMenuItem()
                item.view = BrightnessControlView(title: "All Displays", hardware: true, value: level) { all.set($0) }
                submenu.addItem(item)
                submenu.addItem(.separator())
            }
        }
        for (index, display) in displays.enumerated() {
            if index > 0 { submenu.addItem(.separator()) }
            submenu.addItem(displayHeader(display, multiple: multipleDisplays))
            submenu.addItem(modeStatusItem(display))
            if let mainDisplay = setMainDisplayItem(display, multiple: multipleDisplays) { submenu.addItem(mainDisplay) }
            // In the workspace brightness is a draft. Never expose a second,
            // live slider in the same context that bypasses Apply.
            if target == nil { submenu.addItem(brightnessItem(display)) }
            if let contrast = contrastItem(display) { submenu.addItem(contrast) }
            if let mute = muteItem(display) { submenu.addItem(mute) }
            if let input = inputSourceItem(display) { submenu.addItem(input) }
            if let volume = MonitorControls.shared.level(display.displayID, .volume) {
                let item = NSMenuItem()
                item.view = BrightnessControlView(title: "Monitor Volume", hardware: true, value: Double(volume),
                                                  symbol: "speaker.wave.2.fill") { value in
                    DisplayMediaKeys.shared.setVolume(display, Float(value), feedback: false)
                }
                submenu.addItem(item)
            }
            if let resolution = resolutionItem(display) { submenu.addItem(resolution) }
            if let toggle = hiDPIToggleItem(display) { submenu.addItem(toggle) }
            if let refresh = refreshRateItem(display) { submenu.addItem(refresh) }
            if let modes = displayModeItem(display) { submenu.addItem(modes) }
            if target == nil, DisplayPreview.shared.source == nil {
                let pip = NSMenuItem(title: "Start Picture in Picture",
                                     action: #selector(DisplayMenuAction.startPreview(_:)), keyEquivalent: "")
                pip.target = DisplayMenuAction.shared
                pip.representedObject = display
                pip.image = NSImage(systemSymbolName: "pip", accessibilityDescription: nil)
                pip.toolTip = "Preview \(display.name) without audio or AOM windows."
                submenu.addItem(pip)
            }
        }

        if target == nil {
            submenu.addItem(.separator())
            submenu.addItem(warmthItem())
            submenu.addItem(presetsItem())
        }

        if displays.contains(where: { !$0.isBuiltIn }) {
            submenu.addItem(.separator())
            let keys = NSMenuItem(title: "Use Media Keys for External Displays",
                                  action: #selector(DisplayMediaKeys.setEnabled(_:)), keyEquivalent: "")
            keys.representedObject = !DisplayMediaKeys.shared.enabled
            keys.target = DisplayMediaKeys.shared
            keys.state = DisplayMediaKeys.shared.enabled ? .on : .off
            keys.toolTip = "Brightness follows the pointer. Volume follows the HDMI or DisplayPort output. Requires Accessibility."
            submenu.addItem(keys)
        }
        submenu.addItem(.separator())
        let settings = NSMenuItem(title: "Display Settings…", action: #selector(DisplayMenuAction.openSettings(_:)),
                                  keyEquivalent: "")
        settings.target = DisplayMenuAction.shared
        submenu.addItem(settings)
    }

    // MARK: - Warmth and presets (8.11, spec U-02 and U-01)

    /// Warmth for every display: Off, Warm, Night, and the night window.
    static func warmthItem() -> NSMenuItem {
        let controller = DisplayWarmthController.shared
        let item = NSMenuItem(title: "Warmth", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: controller.isActive ? "sun.horizon.fill" : "sun.horizon",
                             accessibilityDescription: nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let status = NSMenuItem(title: controller.statusText(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        for (title, kelvin) in [("Off", DisplayWarmth.neutralKelvin), ("Warm (4500 K)", DisplayWarmth.warmKelvin),
                                ("Night (2700 K)", DisplayWarmth.nightKelvin)] {
            let choice = NSMenuItem(title: title, action: #selector(DisplayMenuAction.setWarmth(_:)), keyEquivalent: "")
            choice.target = DisplayMenuAction.shared
            choice.representedObject = kelvin
            choice.state = controller.kelvin == kelvin ? .on : .off
            menu.addItem(choice)
        }
        menu.addItem(.separator())
        let window = "Night from \(WarmthSchedule.clock(controller.schedule.nightStartMinute)) to \(WarmthSchedule.clock(controller.schedule.nightEndMinute))"
        let schedule = NSMenuItem(title: window, action: #selector(DisplayMenuAction.toggleWarmthSchedule(_:)), keyEquivalent: "")
        schedule.target = DisplayMenuAction.shared
        schedule.state = controller.schedule.enabled ? .on : .off
        schedule.toolTip = "Turns Night on in this window and back to your choice in the morning."
        menu.addItem(schedule)
        if !controller.failed.isEmpty {
            let warning = NSMenuItem(title: "Couldn’t tint \(controller.failed.joined(separator: ", "))", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            menu.addItem(warning)
        }
        item.submenu = menu
        return item
    }

    /// Saved display presets: apply one, save the current settings, delete.
    static func presetsItem() -> NSMenuItem {
        let store = DisplayPresetStore.shared
        let item = NSMenuItem(title: "Display Presets", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let presets = store.presets
        if let error = store.loadError {
            let warning = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }
        for preset in presets {
            let apply = NSMenuItem(title: preset.trimmedName, action: #selector(DisplayMenuAction.applyPreset(_:)), keyEquivalent: "")
            apply.target = DisplayMenuAction.shared
            apply.representedObject = preset.id
            let names = preset.displays.values.map(\.name).sorted().joined(separator: ", ")
            apply.toolTip = "Apply to \(names). Each mode change can be kept or reverted for 15 seconds."
            menu.addItem(apply)
        }
        if !presets.isEmpty { menu.addItem(.separator()) }
        let save = NSMenuItem(title: "Save Current Settings…", action: #selector(DisplayMenuAction.savePreset(_:)), keyEquivalent: "")
        save.target = DisplayMenuAction.shared
        save.isEnabled = store.loadError == nil
        menu.addItem(save)
        if !presets.isEmpty {
            let delete = NSMenuItem(title: "Delete", action: nil, keyEquivalent: "")
            let deleteMenu = NSMenu()
            for preset in presets {
                let row = NSMenuItem(title: preset.trimmedName, action: #selector(DisplayMenuAction.deletePreset(_:)), keyEquivalent: "")
                row.target = DisplayMenuAction.shared
                row.representedObject = preset.id
                deleteMenu.addItem(row)
            }
            delete.submenu = deleteMenu
            menu.addItem(delete)
        }
        item.submenu = menu
        return item
    }

    // MARK: - Main Display Selection

    private static func setMainDisplayItem(_ display: DisplayTarget, multiple: Bool) -> NSMenuItem? {
        guard multiple, CGDisplayIsMain(display.displayID) == 0 else { return nil }
        let item = NSMenuItem(
            title: "Use as Main Display",
            action: #selector(DisplayMenuAction.setMainDisplay(_:)),
            keyEquivalent: ""
        )
        item.target = DisplayMenuAction.shared
        item.representedObject = display.displayID
        item.image = NSImage(systemSymbolName: "star", accessibilityDescription: nil)
        return item
    }

    // MARK: - Header

    /// The device header. BetterDisplay marks the main display with an "M", so
    /// a multi-display menu says which one owns the menu bar without being
    /// opened. A single-display menu needs no marker to disambiguate.
    private static func displayHeader(_ display: DisplayTarget, multiple: Bool) -> NSMenuItem {
        let isMain = CGDisplayIsMain(display.displayID) != 0
        let suffix = (isMain && multiple) ? "  (M)" : ""
        let item = NSMenuItem(title: display.name + suffix, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.image = NSImage(
            systemSymbolName: display.isBuiltIn ? "laptopcomputer" : "display",
            accessibilityDescription: nil
        )
        item.view = DisplayHeaderView(display: display, isMain: isMain, multiple: multiple)
        return item
    }

    // MARK: - Brightness

    /// A live slider rather than a pair of up/down commands, so a level can be
    /// picked directly. The label names the control method because the two are
    /// not equivalent: a hardware slider moves the backlight, a software one
    /// only scales the image.
    ///
    /// Built from AppKit rather than SwiftUI. A SwiftUI `Slider` inside a menu
    /// competes with the menu for the mouse and needs a hosting view that is
    /// laid out on every open; the native control tracks the drag reliably and
    /// keeps its value while the menu stays open.
    private static func brightnessItem(_ display: DisplayTarget) -> NSMenuItem {
        let path = DisplayBrightnessPath.current(display)
        let measured = DisplayControlService.combinedBrightness(display.displayID)
        guard path.percent(measured) != nil else {
            let item = NSMenuItem(title: "Brightness unavailable", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = "Reopen this menu to check the backlight again."
            return item
        }
        let current = measured ?? 1
        let control = BrightnessControlView(
            title: "Brightness",
            hardware: path != .software,
            value: Double(current),
            onChange: { value in
                guard DisplayControlService.displayUUID(display.displayID) == display.id,
                      DisplayBrightnessPath.current(display) == path else { return }
                _ = DisplayControlService.setCombinedBrightness(display.displayID, Float(value))
            }
        )
        control.setMethod(path.label, detail: path.detail, target: display.name)
        let item = NSMenuItem()
        item.view = control
        return item
    }

    private static func contrastItem(_ display: DisplayTarget) -> NSMenuItem? {
        guard !display.isBuiltIn,
              let value = MonitorControls.shared.level(display.displayID, .contrast) else { return nil }
        let item = NSMenuItem()
        item.view = BrightnessControlView(title: "Contrast · DDC", hardware: true,
                                           value: Double(value), symbol: "circle.lefthalf.filled") { level in
            _ = MonitorControls.shared.request(display.displayID, .contrast, Float(level))
        }
        return item
    }

    private static func muteItem(_ display: DisplayTarget) -> NSMenuItem? {
        guard !display.isBuiltIn,
              let raw = MonitorControls.shared.rawValue(display.displayID, .mute) else { return nil }
        let item = NSMenuItem(title: "Mute Monitor Speakers", action: #selector(DisplayMenuAction.toggleMute(_:)),
                              keyEquivalent: "")
        item.target = DisplayMenuAction.shared
        item.representedObject = display.displayID
        // Several monitors encode "unmuted" as 0 (not MCCS 2), and others
        // return vendor flags in the high byte. Both still toggle to 1.
        item.state = MonitorVCP.normalizedRawValue(raw, for: .mute) == 1 ? .on : .off
        item.image = NSImage(systemSymbolName: item.state == .on ? "speaker.slash.fill" : "speaker.wave.2",
                             accessibilityDescription: nil)
        return item
    }

    private static func inputSourceItem(_ display: DisplayTarget) -> NSMenuItem? {
        guard !display.isBuiltIn,
              MonitorControls.shared.supports(display.displayID, .inputSource) else { return nil }
        let current = MonitorControls.shared.rawValue(display.displayID, .inputSource)
        let lastRequested = MonitorControls.shared.unverifiedRequestedInput(display.displayID)
        let requestLabel = lastRequested.flatMap { code in
            MonitorVCP.inputSources.first(where: { $0.code == code })?.title
        }
        let title = requestLabel.map { "Monitor Input Source · Requested \($0) (unverified)" }
            ?? "Monitor Input Source · DDC"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for source in MonitorVCP.inputSources {
            let option = NSMenuItem(title: source.title,
                                    action: #selector(DisplayMenuAction.setInputSource(_:)), keyEquivalent: "")
            option.target = DisplayMenuAction.shared
            option.representedObject = DisplayInputRequest(displayID: display.displayID, code: source.code)
            option.state = current == source.code ? .on : .off
            menu.addItem(option)
        }
        item.submenu = menu
        item.toolTip = "Switches the monitor to another input; this Mac's picture returns when you switch back. A monitor that doesn't report its input shows no checkmark."
        return item
    }

    // MARK: - Resolution

    /// The resolution slider. BetterDisplay's version waits for the knob to be
    /// released before requesting a mode, so a drag across the range does not
    /// reconfigure the display at every step; this keeps that behavior.
    ///
    /// Omitted when the display offers only one size, or when its current mode
    /// cannot be returned to — see `canReturnToCurrentMode`.
    private static func resolutionItem(_ display: DisplayTarget) -> NSMenuItem? {
        let current = DisplayControlService.currentMode(display.displayID)
        let rate = current?.refreshRate
        // Keep the active backing scale while moving between sizes, so the
        // slider does not silently switch a HiDPI desktop to LoDPI.
        let options = DisplayControlService.resolutionOptions(display.displayID,
                                                              preferringHiDPI: current?.isHiDPI)
        guard options.count > 1 else { return nil }

        let selectable = DisplayControlService.canReturnToCurrentMode(display.displayID)
        let defaultMode = DisplayControlService.defaultMode(display.displayID)

        // Avoid a false selection of the first size when macOS hides the active mode.
        guard let current, options.contains(where: { $0.matchesSize(current) }) else { return nil }
        let view = ResolutionSliderView(
            options: options,
            current: current,
            defaultMode: defaultMode,
            enabled: selectable,
            onCommit: { option in
                // 9.3.1: the rate in use stays, where the size has it. A size's
                // entry stands for all its rates and carries the first of them:
                // the slider could take 120 Hz to 60, back at the same size too.
                DisplayMenuAction.shared.change(display.displayID, pointWidth: option.pointWidth, pointHeight: option.pointHeight,
                                                refreshRate: rate, hiDPI: option.isHiDPI)
            }
        )
        let item = NSMenuItem()
        let hosting = NSHostingView(rootView: view)
        hosting.setFrameSize(hosting.fittingSize)
        item.view = hosting

        guard !selectable else { return item }

        // A display whose current mode is hidden cannot be returned to, so a
        // change would strand it. The slider stays visible but inert, and the
        // reason is stated rather than left to a greyed-out control.
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let warning = NSMenuItem(title: "macOS hides the current mode — changing it cannot be undone from here",
                                 action: nil, keyEquivalent: "")
        warning.isEnabled = false
        submenu.addItem(warning)
        item.submenu = submenu
        return item
    }

    // MARK: - High Resolution

    /// BetterDisplay's High Resolution toggle: switch to the opposite backing
    /// scale at the same point size, holding the desktop's workspace while the
    /// sharpness changes. Omitted when the size has only one scale.
    private static func hiDPIToggleItem(_ display: DisplayTarget) -> NSMenuItem? {
        guard let current = DisplayControlService.currentMode(display.displayID),
              DisplayControlService.canToggleHiDPI(display.displayID) else { return nil }
        let item = NSMenuItem(title: "High Resolution (HiDPI)",
                              action: #selector(DisplayMenuAction.toggleHiDPI(_:)),
                              keyEquivalent: "")
        item.target = DisplayMenuAction.shared
        item.representedObject = HiDPIRequest(displayID: display.displayID, enable: !current.isHiDPI)
        item.state = current.isHiDPI ? .on : .off
        item.isEnabled = DisplayControlService.canReturnToCurrentMode(display.displayID)
        return item
    }

    // MARK: - Refresh rate

    private static func refreshRateItem(_ display: DisplayTarget) -> NSMenuItem? {
        guard let current = DisplayControlService.currentMode(display.displayID) else { return nil }
        let rates = DisplayControlService.refreshRates(display.displayID,
                                                       pointWidth: current.pointWidth,
                                                       pointHeight: current.pointHeight,
                                                       hiDPI: current.isHiDPI)
        guard rates.count > 1 else { return nil }
        let item = NSMenuItem(title: "Refresh Rate", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let selectable = DisplayControlService.canReturnToCurrentMode(display.displayID)
        for hz in rates {
            let entry = NSMenuItem(title: DisplayModeOption.rateText(hz),
                                   action: #selector(DisplayMenuAction.setRefreshRate(_:)),
                                   keyEquivalent: "")
            entry.target = DisplayMenuAction.shared
            entry.representedObject = RefreshRequest(displayID: display.displayID, rate: hz)
            if abs(hz - current.refreshRate) < 0.005 { entry.state = .on }
            entry.isEnabled = selectable && hz > 0 && hz.isFinite
            submenu.addItem(entry)
        }
        item.submenu = submenu
        return item
    }

    // MARK: - Display mode

    /// The full mode list, which BetterDisplay keeps separate from the slider
    /// because it is where an unusual combination is reached: a size at a
    /// backing scale the slider collapsed away, or a rate it does not offer.
    ///
    /// Unlike the slider this shows both scales, so it is the only place a
    /// LoDPI mode at a size the slider resolved to HiDPI can be picked.
    private static func displayModeItem(_ display: DisplayTarget) -> NSMenuItem? {
        let all = DisplayControlService.modes(display.displayID)
        guard all.count > 1 else { return nil }
        guard let current = DisplayControlService.currentMode(display.displayID) else { return nil }

        let item = NSMenuItem(title: "Display Mode", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let selectable = DisplayControlService.canReturnToCurrentMode(display.displayID)

        // Grouped by point size, so the two scales of one size sit together
        // rather than being separated by every other size.
        let grouped = Dictionary(grouping: all) { "\($0.pointWidth)x\($0.pointHeight)" }
        let sizes = grouped.keys.sorted {
            let a = grouped[$0]![0], b = grouped[$1]![0]
            return a.pointWidth != b.pointWidth ? a.pointWidth < b.pointWidth
                                                : a.pointHeight < b.pointHeight
        }

        for (index, key) in sizes.enumerated() {
            if index > 0 { submenu.addItem(.separator()) }
            let entries = grouped[key]!.sorted {
                $0.isHiDPI != $1.isHiDPI ? !$0.isHiDPI : $0.refreshRate < $1.refreshRate
            }
            for option in entries {
                let entry = NSMenuItem(title: option.label,
                                       action: #selector(DisplayMenuAction.setResolution(_:)),
                                       keyEquivalent: "")
                entry.target = DisplayMenuAction.shared
                entry.representedObject = ResolutionRequest(displayID: display.displayID, option: option)
                if option.matches(current) { entry.state = .on }
                entry.isEnabled = selectable
                submenu.addItem(entry)
            }
        }

        item.submenu = submenu
        return item
    }

    // MARK: - Status

    private static func modeStatusItem(_ display: DisplayTarget) -> NSMenuItem {
        let current = DisplayControlService.currentMode(display.displayID)
        let detail = current.map { mode -> String in
            let scale = mode.isHiDPI ? " (HiDPI)" : ""
            return "Active: \(mode.pointWidth) × \(mode.pointHeight)\(scale) @ \(DisplayModeOption.rateText(mode.refreshRate))"
        } ?? "Mode unavailable"
        let item = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.image = NSImage(systemSymbolName: current == nil ? "questionmark.circle" : "checkmark.circle.fill",
                             accessibilityDescription: nil)
        return item
    }
}

// MARK: - Actions

/// Target for the menu's dynamic items. `representedObject` carries the display
/// and value, because NSMenuItem selectors cannot take arguments.
@MainActor
final class DisplayMenuAction: NSObject {
    static let shared = DisplayMenuAction()

    @objc func openSettings(_ sender: NSMenuItem) {
        SystemInfo.open(.displays)
    }

    @objc func setWarmth(_ sender: NSMenuItem) {
        guard let kelvin = sender.representedObject as? Int else { return }
        let controller = DisplayWarmthController.shared
        controller.choose(kelvin)
        GestureHUD.shared.show(title: "Warmth", detail: controller.failed.isEmpty ? controller.choiceText()
                               : "Couldn’t tint \(controller.failed.joined(separator: ", "))",
                               icon: controller.isActive ? "sun.horizon.fill" : "sun.horizon")
    }

    @objc func toggleWarmthSchedule(_ sender: NSMenuItem) {
        let controller = DisplayWarmthController.shared
        controller.setScheduleEnabled(!controller.schedule.enabled)
        GestureHUD.shared.show(title: controller.schedule.enabled ? "Night Schedule On" : "Night Schedule Off",
                               detail: controller.statusText(), icon: "moon")
    }

    @objc func applyPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let preset = DisplayPresetStore.shared.presets.first(where: { $0.id == id }) else { return }
        let result = DisplayPresetStore.shared.apply(preset)
        GestureHUD.shared.show(title: "Display Preset", detail: result, icon: "rectangle.on.rectangle")
    }

    @objc func savePreset(_ sender: NSMenuItem) {
        let alert = NSAlert()
        alert.messageText = "Save Display Preset"
        alert.informativeText = "Saves each connected display’s resolution and refresh rate under this name. A preset with the same name is replaced."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Desk"
        let brightness = NSButton(checkboxWithTitle: "Include brightness", target: nil, action: nil)
        brightness.state = .off
        let stack = NSStackView(views: [field, brightness])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 54)
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        let result = DisplayPresetStore.shared.save(name: field.stringValue, includeBrightness: brightness.state == .on)
        GestureHUD.shared.show(title: "Display Preset", detail: result, icon: "rectangle.on.rectangle")
    }

    @objc func deletePreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let preset = DisplayPresetStore.shared.presets.first(where: { $0.id == id }) else { return }
        guard AOMDelete.ask(.forGood, "Delete “\(preset.trimmedName)”?", "Your displays stay as they are.", button: "Delete Preset") else { return }
        if !DisplayPresetStore.shared.delete(id) {
            GestureHUD.shared.show(title: "Preset Not Deleted", detail: "The presets file couldn’t be written.",
                                   icon: "rectangle.on.rectangle")
        }
    }

    /// Sets a mode, asks to keep it, and says when macOS refused it (9.3.1: the
    /// menu closed and nothing had changed).
    func change(_ id: CGDirectDisplayID, pointWidth: Int, pointHeight: Int, refreshRate: Double?, hiDPI: Bool) {
        guard !DisplayModeConfirmation.shared.apply(id, pointWidth: pointWidth, pointHeight: pointHeight,
                                                    refreshRate: refreshRate, hiDPI: hiDPI) else { return }
        GestureHUD.shared.show(title: "Display Setting Not Changed", detail: "Try it in System Settings › Displays.", icon: "display")
    }

    @objc func startPreview(_ sender: NSMenuItem) {
        guard let display = sender.representedObject as? DisplayTarget,
              DisplayControlService.displayUUID(display.displayID) == display.id,
              CGDisplayIsActive(display.displayID) != 0 else { NSSound.beep(); return }
        DisplayPreview.shared.start(display)
    }

    @objc func setResolution(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? ResolutionRequest else { return }
        let option = request.option
        change(request.displayID, pointWidth: option.pointWidth, pointHeight: option.pointHeight,
               refreshRate: option.refreshRate, hiDPI: option.isHiDPI)
    }

    @objc func setRefreshRate(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? RefreshRequest,
              let current = DisplayControlService.currentMode(request.displayID) else { return }
        change(request.displayID, pointWidth: current.pointWidth, pointHeight: current.pointHeight,
               refreshRate: request.rate, hiDPI: current.isHiDPI)
    }

    @objc func toggleHiDPI(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? HiDPIRequest,
              let current = DisplayControlService.currentMode(request.displayID) else { return }
        // The size holds, so the desktop keeps its room and only the sharpness changes.
        change(request.displayID, pointWidth: current.pointWidth, pointHeight: current.pointHeight,
               refreshRate: current.refreshRate, hiDPI: request.enable)
    }

    @objc func setMainDisplay(_ sender: NSMenuItem) {
        guard let displayID = sender.representedObject as? CGDirectDisplayID,
              !DisplayControlService.setMainDisplay(displayID) else { return }
        GestureHUD.shared.show(title: "Main Display Not Changed", detail: "Try it in System Settings › Displays.", icon: "display")
    }

    @objc func toggleMute(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? CGDirectDisplayID,
              let current = MonitorControls.shared.rawValue(id, .mute) else { return }
        let normalized = MonitorVCP.normalizedRawValue(current, for: .mute)
        _ = MonitorControls.shared.requestRaw(id, .mute, normalized == 1 ? 2 : 1)
    }

    @objc func setInputSource(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? DisplayInputRequest else { return }
        _ = MonitorControls.shared.requestRaw(request.displayID, .inputSource, request.code)
    }
}

/// Menu items are recreated on every open, so these are plain value carriers
/// rather than retained state.
final class DisplayInputRequest: NSObject {
    let displayID: CGDirectDisplayID
    let code: UInt16
    init(displayID: CGDirectDisplayID, code: UInt16) {
        self.displayID = displayID
        self.code = code
    }
}

final class ResolutionRequest: NSObject {
    let displayID: CGDirectDisplayID
    let option: DisplayModeOption
    init(displayID: CGDirectDisplayID, option: DisplayModeOption) {
        self.displayID = displayID; self.option = option
    }
}

final class RefreshRequest: NSObject {
    let displayID: CGDirectDisplayID
    let rate: Double
    init(displayID: CGDirectDisplayID, rate: Double) {
        self.displayID = displayID; self.rate = rate
    }
}

final class HiDPIRequest: NSObject {
    let displayID: CGDirectDisplayID
    let enable: Bool
    init(displayID: CGDirectDisplayID, enable: Bool) {
        self.displayID = displayID; self.enable = enable
    }
}

// MARK: - Views

/// Apple-native device header card displaying display identity and Main status.
final class DisplayHeaderView: NSView {
    init(display: DisplayTarget, isMain: Bool, multiple: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 32))
        build(display: display, isMain: isMain, multiple: multiple)
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    private func build(display: DisplayTarget, isMain: Bool, multiple: Bool) {
        let iconView = NSImageView()
        iconView.image = NSImage(
            systemSymbolName: display.isBuiltIn ? "laptopcomputer" : "display",
            accessibilityDescription: nil
        )
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        let titleLabel = NSTextField(labelWithString: display.name)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        var trailingConstraint = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14)

        if isMain && multiple {
            let badge = NSTextField(labelWithString: "Main")
            badge.font = .systemFont(ofSize: 11, weight: .medium)
            badge.textColor = .labelColor
            badge.alignment = .center
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 4
            badge.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            addSubview(badge)

            NSLayoutConstraint.activate([
                badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                badge.centerYAnchor.constraint(equalTo: centerYAnchor),
                badge.widthAnchor.constraint(equalToConstant: 42),
                badge.heightAnchor.constraint(equalToConstant: 16),
            ])
            trailingConstraint = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -8)
        }

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingConstraint
        ])
    }
}

/// Control Center-style 2-row brightness control: clean typography and full-width slider.
final class BrightnessControlView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let readoutLabel = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let onChange: (Double) -> Void

    init(title: String, hardware: Bool, value: Double, symbol: String? = nil, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 48))
        build(title: title, hardware: hardware, value: value, symbol: symbol)
    }

    required init?(coder: NSCoder) {
        self.onChange = { _ in }
        super.init(coder: coder)
    }

    private func build(title: String, hardware: Bool, value: Double, symbol: String?) {
        let minimum = hardware ? 0.0 : 0.1
        let clamped = min(1, max(minimum, value))

        // 1. Icon
        let iconView = NSImageView()
        iconView.image = NSImage(
            systemSymbolName: symbol ?? (hardware ? "sun.max.fill" : "sun.min.fill"),
            accessibilityDescription: title
        )
        iconView.contentTintColor = hardware ? .controlAccentColor : .systemOrange
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        // 2. Title Label (Crisp primary label)
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        // 3. Method Badge (Hardware / Software)
        badgeLabel.stringValue = hardware ? "Hardware" : "Software"
        badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = .labelColor
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = 3
        badgeLabel.layer?.backgroundColor = (hardware
            ? NSColor.secondaryLabelColor.withAlphaComponent(0.12)
            : NSColor.systemOrange.withAlphaComponent(0.15)).cgColor
        addSubview(badgeLabel)

        // 4. Percentage Readout (Sharp monospaced digits)
        readoutLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        readoutLabel.textColor = .labelColor
        readoutLabel.alignment = .right
        readoutLabel.stringValue = "\(Int((clamped * 100).rounded()))%"
        readoutLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(readoutLabel)

        // 5. Slider
        slider.minValue = minimum
        slider.maxValue = 1
        slider.doubleValue = clamped
        slider.setAccessibilityLabel(title)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(slider)

        NSLayoutConstraint.activate([
            // Top Row
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            badgeLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            badgeLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: readoutLabel.leadingAnchor, constant: -4),
            badgeLabel.heightAnchor.constraint(equalToConstant: 16),

            readoutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            readoutLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            readoutLabel.widthAnchor.constraint(equalToConstant: 44),

            // Bottom Row (Full width slider)
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            slider.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 6),
            slider.heightAnchor.constraint(equalToConstant: 16),
        ])

        toolTip = hardware
            ? "Adjusts the monitor’s hardware setting."
            : "This display has no backlight control; brightness is applied via software gamma."
    }

    func setMethod(_ method: String, detail: String, target: String) {
        badgeLabel.stringValue = " \(method) "
        slider.setAccessibilityLabel("Brightness for \(target), \(method)")
        toolTip = detail
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        let value = sender.doubleValue
        readoutLabel.stringValue = "\(Int((value * 100).rounded()))%"
        onChange(value)
    }
}

/// Clean Apple-style resolution slider card with crisp mode labels and HiDPI badge.
struct ResolutionSliderView: View {
    let options: [DisplayModeOption]
    let current: DisplayModeOption?
    let defaultMode: DisplayModeOption?
    let enabled: Bool
    let onCommit: (DisplayModeOption) -> Void

    @State private var index: Double

    init(options: [DisplayModeOption],
         current: DisplayModeOption?,
         defaultMode: DisplayModeOption?,
         enabled: Bool,
         onCommit: @escaping (DisplayModeOption) -> Void) {
        self.options = options
        self.current = current
        self.defaultMode = defaultMode
        self.enabled = enabled
        self.onCommit = onCommit
        let start = options.firstIndex { option in
            guard let current else { return false }
            return option.matchesSize(current)
        } ?? 0
        _index = State(initialValue: Double(start))
    }

    private var selected: DisplayModeOption? {
        let i = Int(index.rounded())
        guard options.indices.contains(i) else { return nil }
        return options[i]
    }

    private var percentage: Int? {
        guard let selected, let defaultMode, defaultMode.pointWidth > 0 else { return nil }
        return Int((Double(selected.pointWidth) / Double(defaultMode.pointWidth) * 100).rounded())
    }

    private var isDefault: Bool {
        guard let selected, let defaultMode else { return false }
        return selected.matchesSize(defaultMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Top row: Icon + Dimensions + Badges
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.2x1.fill")
                    .aomText(.system(.callout), Color.accentColor)

                if let selected {
                    Text("\(selected.pointWidth) × \(selected.pointHeight)")
                        .aomText(.system(.callout, design: .default, weight: .semibold), Color(nsColor: .labelColor))

                    if selected.isHiDPI {
                        Text("HiDPI")
                            .aomText(.system(.subheadline, weight: .bold), .white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor))
                    }

                    if isDefault {
                        Text("Default")
                            .aomText(.system(.subheadline, weight: .medium), AOMColor.textGuide)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    } else if let percentage {
                        Text("\(percentage)%")
                            .aomText(.system(.subheadline, weight: .medium).monospacedDigit(), AOMColor.textGuide)
                    }
                }
                Spacer()
            }

            // Slider track
            Slider(value: $index, in: 0...Double(max(0, options.count - 1)), step: 1) { editing in
                if !editing, let selected { onCommit(selected) }
            }
            .disabled(!enabled)
            .controlSize(.small)
            .accessibilityLabel("Resolution")
            // The size alone: the rate in use stays.
            .accessibilityValue(selected.map { "\($0.pointWidth) × \($0.pointHeight)" + ($0.isHiDPI ? " HiDPI" : "") } ?? "Mode unavailable")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(width: 280)
        .help(enabled
              ? "Drag to a size; the mode is applied when you release"
              : "The current mode is hidden by macOS, so changing it cannot be undone from here")
    }
}
