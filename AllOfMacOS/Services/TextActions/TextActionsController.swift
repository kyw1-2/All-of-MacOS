import AOMCore
import AppKit
import Carbon
import Combine

/// The saved Text Actions settings, published for the page and the engine.
/// Tests and isolated UI previews get a store that never touches a defaults
/// domain, so a preview flag never leaks into the next preview run.
@MainActor
final class TextActionsPreferences: ObservableObject {
    static let shared = TextActionsPreferences()

    @Published var settings: TextActionsSettings {
        didSet {
            guard settings != oldValue, !reloading, let defaults else { return }
            settings.save(to: defaults)
            stored = defaults.data(forKey: TextActionsSettings.defaultsKey)
        }
    }
    /// What they were read from, or saved as.
    private var stored: Data?

    private let defaults: UserDefaults?
    private var reloading = false
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults? = (PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard) {
        self.defaults = defaults
        stored = defaults?.data(forKey: TextActionsSettings.defaultsKey)
        settings = defaults.map(TextActionsSettings.load(from:)) ?? TextActionsSettings()
        // Reset Preferences and a restored backup rewrite the stored value.
        observer = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        guard let defaults else { return }
        // Told of every setting in AOM; these are read only when they changed.
        let data = defaults.data(forKey: TextActionsSettings.defaultsKey)
        guard data != stored else { return }
        stored = data
        let next = TextActionsSettings.load(from: defaults)
        guard next != settings else { return }
        reloading = true
        settings = next
        reloading = false
    }
}

/// Runs Text Actions: watches for the end of a selection while the master
/// switch is on, reads it off the main thread, shows the bar, runs the
/// clicked action, and keeps the Workspace tile and the status menu current.
/// Nothing is installed while it is off, and nothing runs in previews or tests.
@MainActor
final class TextActionsController {
    static let shared = TextActionsController()

    let preferences: TextActionsPreferences
    let bar = TextActionBarController()
    private let monitor = TextSelectionMonitor()
    private(set) var isRunning = false
    /// Bumped by every mouse down and every new read, so a late answer for an
    /// older selection is dropped.
    private var generation = 0
    private var anchorBox: TextSelectionAnchorBox?
    /// The look at a selection that goes on or waits its turn.
    private var reading: AOMCancelFlag?
    private var pendingAction: AOMCancelFlag?
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var gateObservation: NSKeyValueObservation?
    private var automationOn = AutomationGate.isOn

    init(preferences: TextActionsPreferences? = nil) {
        self.preferences = preferences ?? .shared
        bar.onPerform = { [weak self] item, variant, alternate in
            self?.perform(item, variant: variant, alternate: alternate)
        }
        self.preferences.$settings
            .removeDuplicates()
            .sink { [weak self] _ in
                // `$settings` fires before the value is stored: act on the next turn.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.settingsChanged() } }
            }
            .store(in: &cancellables)
        AOMModuleStatusBoard.textActions.setOn = { [weak self] on in self?.setOn(on) }
        updateStatus()
    }

    // MARK: Entry points

    func start() {
        guard !isRunning, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        isRunning = true
        monitor.onMouseDown = { [weak self] point, clickCount in self?.mouseDown(at: point, clickCount: clickCount) }
        monitor.onGesture = { [weak self] gesture in self?.selectionEnded(gesture) }
        // Pause AOM, the master switch and Accessibility can change at any time.
        TriggerSuppression.shared.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.environmentChanged() } }
            }
            .store(in: &cancellables)
        let center = NotificationCenter.default
        gateObservation = AutomationGate.observe { [weak self] in
            guard let self, AutomationGate.isOn != self.automationOn else { return }
            self.automationOn = AutomationGate.isOn
            self.environmentChanged()
        }
        for name in [PermissionWatchdog.accessibilityLost, PermissionWatchdog.accessibilityRecovered] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.environmentChanged() }
            })
        }
        applyMonitors()
        updateStatus()
    }

    func setOn(_ on: Bool) {
        preferences.settings.isOn = on
    }

    /// The shortcut: the bar for whatever is selected in the front app, with
    /// or without the master switch, by Accessibility or (when the app shares
    /// nothing) by ⌘C with the clipboard put back.
    func showForCurrentSelection() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if let block = TextActionsGate.check(environment(for: app, precise: true), settings: preferences.settings, automatic: false) {
            notify(block)
            return
        }
        supersede()
        read(app: app, pointer: nil, automatic: false, anchor: nil, token: generation)
    }

    func statusMenuItems() -> [NSMenuItem] {
        let on = preferences.settings.isOn
        let item = TextActionsMenuAction.item("Text Actions", symbol: "character.cursor.ibeam") { [weak self] in
            self?.setOn(!on)
        }
        item.state = on ? .on : .off
        item.toolTip = on ? "Stop showing actions over selected text" : "Show actions over selected text"
        return [item]
    }

    // MARK: Status

    func updateStatus() {
        let settings = preferences.settings
        let status = AOMModuleStatusBoard.textActions
        let paused = !AutomationGate.isOn || TriggerSuppression.shared.isPaused
        status.isOn = settings.isOn
        status.count = nil
        status.detail = Self.statusDetail(settings, paused: paused)
        status.attention = settings.isOn && !AXIsProcessTrusted() ? "Needs Accessibility to read the selection" : nil
    }

    /// "10 actions · not in 5 apps", "Paused with AOM" or "Off".
    nonisolated static func statusDetail(_ settings: TextActionsSettings, paused: Bool) -> String {
        guard settings.isOn else { return "Off" }
        if paused { return "Paused with AOM" }
        let actions = settings.enabledActions.count
        let apps = settings.excludedBundleIDs.count
        var parts = ["\(actions) \(actions == 1 ? "action" : "actions")"]
        if apps > 0 { parts.append("not in \(apps) \(apps == 1 ? "app" : "apps")") }
        return parts.joined(separator: " · ")
    }

    private func settingsChanged() {
        pendingAction?.set()
        pendingAction = nil
        if isRunning { applyMonitors() }
        if !preferences.settings.isOn, bar.isVisible { bar.dismiss(.action) }
        updateStatus()
    }

    private func environmentChanged() {
        pendingAction?.set()
        pendingAction = nil
        if isRunning { applyMonitors() }
        if bar.isVisible, !AutomationGate.isOn || TriggerSuppression.shared.isPaused { bar.dismiss(.paused) }
        updateStatus()
    }

    /// Monitors only while the master switch and AOM are on.
    /// 7.3: the module switch.
    var moduleOn = true {
        didSet {
            guard moduleOn != oldValue else { return }
            if !moduleOn { pendingAction?.set(); pendingAction = nil }
            applyMonitors()
            updateStatus()
        }
    }

    private func applyMonitors() {
        let settings = preferences.settings
        let active = moduleOn && settings.isOn && AutomationGate.isOn
        monitor.update(.init(drag: active && settings.showsOnDrag,
                             clicks: active && settings.showsOnDoubleClick,
                             keyboard: active && settings.showsOnKeyboardSelection,
                             keyboardDelay: max(0.35, settings.showDelay + 0.3)))
    }

    /// 8.19 perf: the per-click pre-checks (mouse-down, selection end, the
    /// reads behind them) use the notification-updated lock cache; only an
    /// action the person asked for (`precise`) pays the WindowServer round
    /// trip, which used to run two or three times per click on main. 9.3.1:
    /// whether AOM may read the selection is asked of macOS the same way.
    private func environment(for app: NSRunningApplication, precise: Bool = false) -> TextActionsEnvironment {
        let suppression = TriggerSuppression.shared
        return TextActionsEnvironment(isTrusted: precise ? AXIsProcessTrusted() : AOMPermissionCache.accessibilityTrusted,
                                      automationOn: AutomationGate.isOn,
                                      paused: suppression.isPaused || suppression.isPaused(forApp: app.bundleIdentifier),
                                      secureInput: IsSecureEventInputEnabled(),
                                      screenLocked: precise ? ScreenLock.isLocked : ScreenLock.isLockedForPolling,
                                      bundleID: app.bundleIdentifier)
    }

    // MARK: Reading the selection

    private func mouseDown(at point: CGPoint, clickCount: Int) {
        supersede()
        // A double or triple click is compared with the selection before its first click.
        guard TextSelectionMonitor.startsNewAnchor(clickCount: clickCount) || anchorBox == nil else { return }
        anchorBox?.isStale.set()
        anchorBox = nil
        let settings = preferences.settings
        guard settings.showsOnDrag || settings.showsOnDoubleClick, let app = NSWorkspace.shared.frontmostApplication,
              TextActionsGate.check(environment(for: app), settings: settings, automatic: true) == nil else { return }
        let box = TextSelectionAnchorBox()
        anchorBox = box
        let pid = app.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        TextSelectionReader.queue.async { TextSelectionReader.fill(box, pid: pid, pointer: point, primaryHeight: primaryHeight) }
    }

    /// Whatever is being read is of an older selection. 9.2 (re-review 14-9):
    /// in an app that was slow to answer, looks at clicks long past still
    /// took their time one after the other, and the bar for the real
    /// selection waited behind them.
    private func supersede() {
        generation &+= 1
        reading?.set()
        reading = nil
        pendingAction?.set()
        pendingAction = nil
    }

    private func selectionEnded(_ gesture: TextSelectionMonitor.Gesture) {
        if gesture.kind == .keyboard { supersede() }
        let token = generation
        let settings = preferences.settings
        guard let app = NSWorkspace.shared.frontmostApplication,
              TextActionsGate.check(environment(for: app), settings: settings, automatic: true) == nil else { return }
        let anchor = TextSelectionMonitor.comparesWithMouseDown(gesture.kind) ? anchorBox : nil
        let delay = TextSelectionMonitor.settledDelay(kind: gesture.kind, userDelay: settings.showDelay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.read(app: app, pointer: gesture.pointer, automatic: true, anchor: anchor,
                          token: token, gesture: gesture.kind)
            }
        }
    }

    private func read(app: NSRunningApplication, pointer: CGPoint?, automatic: Bool,
                      anchor: TextSelectionAnchorBox?, token: Int, attempt: Int = 0,
                      gesture: TextSelectionMonitor.Gesture.Kind? = nil) {
        let pid = app.processIdentifier
        // NSScreen is main-actor state; capture the coordinate transform here.
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let stale = AOMCancelFlag()
        reading = stale
        TextSelectionReader.queue.async { [weak self] in
            let before = anchor?.pid == pid ? anchor : nil
            guard !stale.isSet, before?.isOnControl != true else { return }
            let read = TextSelectionReader.readAttributes(pid: pid, pointer: pointer, primaryHeight: primaryHeight,
                dragAnchor: gesture == .drag ? (before?.focusedAnchor ?? before?.anchor) : nil, stale: stale)
            let unchanged = read.map { read in
                [before?.anchor, before?.focusedAnchor].compactMap { $0 }.contains { snapshot in
                    TextActionsGate.isUnchangedSelection(anchor: snapshot.range, final: read.attributes.range,
                        sameElement: snapshot.element.isSame(as: read.element),
                        initialText: snapshot.selectedText, finalText: read.attributes.selectedText,
                        initialBounds: snapshot.bounds, finalBounds: read.attributes.bounds)
                }
            } ?? false
            var traits: TextSelectionTraits?
            if let read, TextActionsGate.check(read.attributes) == nil, let text = read.attributes.selectedText {
                traits = TextSelectionClassifier.classify(text)
            }
            AOMMain.async {
                self?.finishRead(app: app, read: read, traits: traits, unchanged: unchanged, pointer: pointer,
                                 automatic: automatic, token: token, attempt: attempt,
                                 anchor: anchor, gesture: gesture)
            }
        }
    }

    private func finishRead(app: NSRunningApplication, read: (attributes: TextSelectionAttributes, element: TextSelectionElement)?,
                            traits: TextSelectionTraits?, unchanged: Bool, pointer: CGPoint?, automatic: Bool,
                            token: Int, attempt: Int, anchor: TextSelectionAnchorBox?,
                            gesture: TextSelectionMonitor.Gesture.Kind?) {
        guard generation == token else { return }
        let settings = preferences.settings
        let environment = environment(for: app, precise: !automatic)
        // The rules again on the main thread: the app, the pause or secure input may have changed.
        guard TextActionsGate.check(environment, settings: settings, automatic: automatic) == nil,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
        let before = anchor?.pid == app.processIdentifier ? anchor?.anchor : nil
        let click = automatic && (gesture == .doubleClick || gesture == .tripleClick)
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let bounds = read?.attributes.bounds.map {
            TextActionBarPlacement.appKitRect($0, primaryHeight: primaryHeight)
        }
        let verifiedTextTarget = read?.attributes.isTextTarget == true && read?.attributes.isVerifiedContext == true
        let confirmed = !click || TextActionsGate.confirmedClickSelection(
            gesture: gesture, anchorAvailable: before != nil,
            sameElement: before?.element.isSame(as: read?.element) ?? false,
            initialRange: before?.range, finalRange: read?.attributes.range,
            initialText: before?.selectedText, finalText: read?.attributes.selectedText,
            finalBounds: bounds, pointer: pointer, verifiedTextTarget: verifiedTextTarget,
            directTextSelection: TextActionsGate.textRoles.contains(read?.attributes.role ?? ""))
        let mayCopy = TextActionsGate.mayUseCopyFallback(automatic: automatic, gesture: gesture,
            bundleID: app.bundleIdentifier, verifiedTextTarget: verifiedTextTarget,
            startedOnText: before?.isTextTarget == true, startRole: before?.role, optedIn: settings.readsWithCopy) &&
            TextActionsGate.mayReadWithCopy(read?.attributes, settings: settings, automatic: automatic, environment: environment)
        let blocked = read.map { TextActionsGate.isBlocked($0.attributes) } ?? false
        // An unselected native table at mouse-down is ambiguous, not a
        // permanent veto on a real text selection returned at mouse-up.
        let startBlocked = before?.isBlocked == true &&
            !TextActionsGate.collectionRoles.contains(before?.role ?? "")
        let decision = TextActionsGate.disposition(automatic: automatic, attempt: attempt,
            blocked: blocked || (automatic && startBlocked),
            hasSelection: traits != nil, unchanged: unchanged, click: click, confirmed: confirmed, mayCopy: mayCopy,
            incomplete: !startBlocked && read?.attributes.isBlocked == true && read?.attributes.role == nil)
        switch decision {
        case .blocked:
            if !automatic {
                notify(TextActionsGate.isPasswordField(role: read?.attributes.role, subrole: read?.attributes.subrole)
                    ? .passwordField : .notText)
            }
            return
        case .retry:
            // Retain the first click's anchors and generation across the retry.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self, self.generation == token,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                self.read(app: app, pointer: pointer, automatic: true, anchor: anchor,
                          token: token, attempt: 1, gesture: gesture)
            }
            return
        case .present:
            guard let read, let traits, let text = read.attributes.selectedText else { return }
            present(TextSelection(text: text, traits: traits, attributes: read.attributes, element: read.element,
                pid: app.processIdentifier, bundleID: app.bundleIdentifier, appName: app.localizedName, source: .accessibility),
                pointer: pointer, automatic: automatic)
            return
        case .ignore:
            if !automatic { notify(.noSelection) }
            return
        case .copy:
            break
        }
        TextActionPasteboard.readSelectionWithCopy(in: app, automatic: automatic,
                                                  isCancelled: { [weak self] in self?.generation != token }) { [weak self] text in
            guard let self, self.generation == token else { return }
            guard let text else {
                if !automatic { self.notify(.noSelection) }
                return
            }
            TextSelectionReader.queue.async { [weak self] in
                let traits = TextSelectionClassifier.classify(text)
                AOMMain.async {
                    guard let self, self.generation == token,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                          TextActionsGate.check(self.environment(for: app, precise: !automatic), settings: self.preferences.settings,
                              automatic: automatic) == nil else { return }
                    let selection = TextSelection(text: text, traits: traits, attributes: read?.attributes ?? TextSelectionAttributes(),
                                                  element: read?.element, pid: app.processIdentifier,
                                                  bundleID: app.bundleIdentifier, appName: app.localizedName, source: .copy)
                    self.present(selection, pointer: pointer ?? NSEvent.mouseLocation, automatic: automatic)
                }
            }
        }
    }

    /// Builds the bar for a selection and shows it next to the text.
    private func present(_ selection: TextSelection, pointer: CGPoint?, automatic: Bool) {
        let settings = preferences.settings
        let traits = selection.traits
        let context = TextActionContext(
            editability: selection.editability,
            calculation: settings.isOn(.calculate) && traits.isCalculatorCandidate ? AOMCalculator.evaluate(traits.text) : nil,
            total: settings.isOn(.calculate) ? SelectionTotal.parse(traits.text) : nil,
            chatGPTInstalled: settings.isOn(.askChatGPT) && TextActionPerformer.chatGPTApplicationURL() != nil,
            clipboardHasContent: !settings.isOn(.paste) || NSPasteboard.general.types?.isEmpty == false)
        let actions = TextActionApplicability.actions(settings: settings, traits: traits, context: context)
        let items = TextActionBarItems.make(actions, traits: traits, context: context, speaking: TextCaptureSpeech.shared.isSpeaking)
        guard !items.isEmpty else {
            if !automatic { GestureHUD.shared.show(title: "No Actions", detail: "None of the switched-on actions apply to this text.") }
            return
        }
        let screens = NSScreen.screens.map { TextActionScreen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let bounds = selection.attributes.bounds.map { TextActionBarPlacement.appKitRect($0, primaryHeight: primaryHeight) }
        // The shortcut places the bar at the selection wherever the pointer is;
        // without bounds every trigger falls back to the pointer.
        let place: CGPoint? = bounds == nil ? (pointer ?? NSEvent.mouseLocation) : (automatic ? pointer : nil)
        guard let anchor = TextActionBarPlacement.anchor(selection: bounds, pointer: place, screens: screens) else { return }
        bar.show(items, for: selection, context: context, anchor: anchor, pointer: place, settings: settings)
    }

    // MARK: Running actions

    private func perform(_ item: TextActionBarItem, variant: TextTransformVariant?, alternate: Bool) {
        // The preview bar acts on nothing: no clipboard, no keys, no links.
        guard !PresetManager.isUIPreview else { bar.dismiss(.action); return }
        guard let selection = bar.selection else { return }
        let settings = preferences.settings
        let context = bar.context
        guard let app = NSRunningApplication(processIdentifier: selection.pid), TextActionPasteboard.canRead(from: app) else {
            bar.dismiss(.action)
            return
        }
        // The privacy rules once more, at the moment of the click.
        if let block = TextActionsGate.check(environment(for: app, precise: true), settings: settings, automatic: false) {
            bar.dismiss(.paused)
            notify(block)
            return
        }
        if TextActionPerformer.hidesBarFirst(item, variant: variant, alternate: alternate, editability: selection.editability) {
            bar.dismiss(.action)
        }
        pendingAction?.set()
        let action = AOMCancelFlag()
        pendingAction = action
        TextActionPerformer.perform(item, variant: variant, alternate: alternate, selection: selection, context: context,
                                    settings: settings, cancelled: action) { [weak self] outcome in
            // A result for an old action cannot dismiss or confirm a newer
            // selection's bar.
            guard let self, self.pendingAction === action, !action.isSet else { return }
            self.pendingAction = nil
            switch outcome {
            case .done:
                self.bar.dismiss(.action)
            case .confirmed(let word):
                if self.bar.isVisible { self.bar.confirm(word) }
            case .failed(let title, let detail):
                self.bar.dismiss(.action)
                GestureHUD.shared.show(title: title, detail: detail)
            }
        }
    }

    /// Why the shortcut showed nothing, in a HUD (it never takes focus).
    private func notify(_ block: TextActionsBlock) {
        let detail: String
        switch block {
        case .noSelection:
            detail = preferences.settings.readsWithCopy
                ? "Select some text first."
                : "Select some text first. If the app hides its selection, turn on Use Copy to Read the Selection."
        case .noAccessibility:
            detail = "Allow All of MacOS in System Settings › Privacy & Security › Accessibility."
        default:
            detail = block.description + "."
        }
        GestureHUD.shared.show(title: "Text Actions", detail: detail)
    }

    /// Isolated UI previews only: the real floating bar over a sample
    /// selection near the bottom of the main screen, so the panel itself can
    /// be checked in a screenshot. Its items run nothing (`perform`).
    func showPreviewBar(sample: String) {
        guard PresetManager.isUIPreview, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        var settings = preferences.settings
        settings.hideDelay = TextActionsSettings.hideDelayRange.upperBound
        let traits = TextSelectionClassifier.classify(sample)
        var attributes = TextSelectionAttributes()
        attributes.selectedText = sample
        attributes.isSettable = true
        let selection = TextSelection(text: sample, traits: traits, attributes: attributes, element: nil,
                                      pid: ProcessInfo.processInfo.processIdentifier, bundleID: nil, appName: "Preview",
                                      source: .accessibility)
        let context = TextActionContext(editability: .editable, calculation: nil,
                                        chatGPTInstalled: TextActionPerformer.chatGPTApplicationURL() != nil,
                                        clipboardHasContent: true)
        let items = TextActionBarItems.make(TextActionApplicability.actions(settings: settings, traits: traits, context: context),
                                            traits: traits, context: context, speaking: false)
        let visible = screen.visibleFrame
        let anchor = CGRect(x: visible.midX - 140, y: visible.minY + visible.height * 0.22, width: 280, height: 18)
        bar.show(items, for: selection, context: context, anchor: anchor, pointer: CGPoint(x: anchor.midX, y: anchor.midY),
                 settings: settings)
    }
}

/// A menu item that keeps its closure (NSMenuItem holds its target weakly).
final class TextActionsMenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run(_ sender: Any?) { handler() }

    static func item(_ title: String, symbol: String?, _ handler: @escaping () -> Void) -> NSMenuItem {
        let action = TextActionsMenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }
}
