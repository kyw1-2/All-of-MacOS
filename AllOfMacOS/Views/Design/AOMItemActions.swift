import AppKit
import AOMCore
import SwiftUI

// 9.3 (U2): what can be done to a thing is said once, as a list of
// `AOMBarAction`. The bar at the foot of the window or panel, the right-click
// menu, the "…" at the end of a row and VoiceOver's actions are all made from
// that list, so they have the same words in the same order and nothing is in
// one of them alone.

/// What can be done to a capture, a clip, a file or an automation, in the one
/// order AOM shows it in. The word, the symbol and the key belong to the
/// action, not to the screen: a picture on the screen is copied with the word
/// and the key it is copied with in the gallery.
enum AOMVerb: String, CaseIterable {
    // With the thing itself. The bar shows the first of these.
    case run, turnOn, turnOff, paste, pastePlain, pasteAs, open, copy, copyAsSteps, copyPlain, addToStack, edit, annotate, editRecording
    case save, saveAs, dragAsFile, pinToScreen, share, airDrop, makeZip, forWindows, forExcel, asMarkdown, withoutLocation, searchable, convert, fitSize, compare, checkSubmission, remindMe
    // A look at it, and where it is.
    case quickLook, openInWindow, showIn, openWith, openLink, downloadSource, showInFinder
    // What AOM does with it.
    case keep, pin, pinToToday, pinboards, pinAsCard, tags, clearNote, rename, duplicate, expire, reopen, choose
    // Something made of it.
    case extractText, copyTable, removeBackground, pinTextAsCard, copyCode, changeImage, copyAs, copyFile, copyPath, copyPathAs
    case linkedItems, moveTo, copyTo, compress, extractFiles, print, info, runScript
    // The window it is in.
    case opacity, zoom, frame, lock, lockPosition, allOpen, close, closeAll
    // Away with it.
    case removeFromShelf, removeFromHistory, delete, moveToTrash

    /// Between two groups a menu has a line.
    var group: Int {
        let first: [AOMVerb] = [.quickLook, .keep, .extractText, .opacity, .removeFromShelf]
        return first.lastIndex { $0.position <= position }.map { $0 + 1 } ?? 0
    }

    var position: Int { Self.positions[self] ?? 0 }
    private static let positions = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

    var title: String { face.title }
    var symbol: String { face.symbol }

    private var face: (title: String, symbol: String) {
        switch self {
        case .run: ("Run", "play")
        case .turnOn: ("Turn On", "play.circle")
        case .turnOff: ("Turn Off", "pause.circle")
        case .paste: ("Paste", "doc.on.clipboard")
        case .pastePlain: ("Paste as Plain Text", "textformat")
        case .pasteAs: ("Paste As", "wand.and.stars")
        case .open: ("Open", "arrow.up.forward.app")
        case .copy: ("Copy", "doc.on.doc")
        case .copyAsSteps: ("Copy as Steps", "list.number")
        case .copyPlain: ("Copy as Plain Text", "textformat")
        case .addToStack: ("Add to Paste Stack", "square.stack")
        case .edit: ("Edit…", "square.and.pencil")
        case .annotate: ("Annotate", "pencil.tip.crop.circle")
        case .editRecording: ("Edit Recording", "scissors")
        case .save: ("Save", "square.and.arrow.down")
        case .saveAs: ("Save As…", "square.and.arrow.down.on.square")
        case .dragAsFile: ("Drag as File…", "doc.badge.plus")
        case .pinToScreen: ("Pin to Screen", "pin")
        case .share: ("Share…", "square.and.arrow.up")
        case .airDrop: ("AirDrop…", "dot.radiowaves.left.and.right")
        case .makeZip: ("Make ZIP", "doc.zipper")
        case .forWindows: ("For Windows", "pc")
        case .forExcel: ("Make a Copy for Excel", "tablecells")
        case .asMarkdown: ("As Markdown", "doc.richtext")
        case .withoutLocation: ("Copy Without Location", "location.slash")
        case .searchable: ("Make Searchable", "text.magnifyingglass")
        case .fitSize: ("Fit to a Size…", "arrow.down.right.and.arrow.up.left")
        case .convert: ("Convert…", "arrow.triangle.2.circlepath")
        case .compare: ("Compare", "square.split.2x1")
        case .checkSubmission: ("Check Submission…", "checklist")
        case .remindMe: ("Remind Me", "bell")
        case .quickLook: ("Quick Look", "eye")
        case .openInWindow: ("Open in Window", "macwindow")
        case .showIn: ("Show In", "tray.full")
        case .openWith: ("Open With", "arrow.up.forward.square")
        case .openLink: ("Open Link", "safari")
        case .downloadSource: ("Download Source…", "arrow.down.circle")
        case .showInFinder: ("Show in Finder", "folder")
        case .keep: ("Keep in History", "bookmark")
        case .pin: ("Pin", "pin")
        case .pinToToday: ("Pin to Today", "pin")
        case .pinboards: ("Pinboards", "pin")
        case .pinAsCard: ("Pin as Card", "rectangle.on.rectangle")
        case .tags: ("Tags", "tag")
        case .clearNote: ("Clear Note", "note")
        case .rename: ("Rename…", "pencil")
        case .duplicate: ("Duplicate", "plus.square.on.square")
        case .expire: ("Expire", "timer")
        case .reopen: ("Reopen in Quick Access", "rectangle.bottomhalf.inset.filled")
        case .choose: ("Select", "checkmark.circle")
        case .extractText: ("Extract Text", "text.viewfinder")
        case .copyTable: ("Copy Table", "tablecells")
        case .removeBackground: ("Remove Background", "person.and.background.dotted")
        case .pinTextAsCard: ("Pin Text as Card", "text.rectangle")
        case .copyCode: ("Copy QR Code", "qrcode.viewfinder")
        case .changeImage: ("Change Image", "slider.horizontal.3")
        case .copyAs: ("Copy As", "wand.and.stars")
        case .copyFile: ("Copy File", "doc")
        case .copyPath: ("Copy Path", "link")
        case .copyPathAs: ("Copy Path As", "link")
        case .linkedItems: ("Linked Items", "link.circle")
        case .moveTo: ("Move To…", "folder.badge.plus")
        case .copyTo: ("Copy To…", "plus.rectangle.on.folder")
        case .compress: ("Compress Media & PDFs", "arrow.down.right.and.arrow.up.left")
        case .extractFiles: ("Extract Files…", "tray.and.arrow.up")
        case .print: ("Print…", "printer")
        case .info: ("Get Info", "info.circle")
        case .runScript: ("My Scripts", "terminal")
        case .opacity: ("Opacity", "circle.lefthalf.filled")
        case .zoom: ("Zoom", "plus.magnifyingglass")
        case .frame: ("Frame", "square.dashed")
        case .lock: ("Lock and Hide on Mouse Over", "lock")
        case .lockPosition: ("Lock Position", "lock.square")
        case .allOpen: ("All Open Captures", "square.stack")
        case .close: ("Close", "xmark")
        case .closeAll: ("Close All", "xmark.rectangle")
        case .removeFromShelf: ("Remove from Shelf", "minus.circle")
        case .removeFromHistory: ("Remove from History…", "trash")
        case .delete: ("Delete", "trash")
        case .moveToTrash: ("Move to Trash", "trash")
        }
    }

    /// The key that does it wherever it can be done. The page listens for it
    /// where its list has the keys, so typing in a field stays typing.
    var key: SwiftUI.KeyboardShortcut? {
        switch self {
        case .copy: .init("c", modifiers: .command)
        case .edit, .annotate, .editRecording: .init("e", modifiers: .command)
        case .save: .init("s", modifiers: .command)
        case .saveAs: .init("s", modifiers: [.command, .shift])
        case .pinToScreen: .init("p", modifiers: .command)
        case .quickLook: .init("y", modifiers: .command)
        case .openLink: .init("o", modifiers: .command)
        case .rename: .init("r", modifiers: .command)
        case .lock: .init("t", modifiers: .command)
        case .close: .init("w", modifiers: .command)
        case .removeFromShelf, .removeFromHistory, .delete, .moveToTrash: .init(.delete, modifiers: .command)
        default: nil
        }
    }

    /// At the end of the menu and written in red.
    var role: ButtonRole? { group == 5 ? .destructive : nil }
}

extension AOMBarAction {
    /// `title`: for one that says what it does it to ("Copy 3 Captures").
    init(_ verb: AOMVerb, _ title: String? = nil, id: String? = nil, key: SwiftUI.KeyboardShortcut? = nil,
         isOn: Bool? = nil, help: String? = nil, run: @escaping @MainActor () -> Void) {
        self.init(id: id ?? verb.rawValue, title: title ?? verb.title, identity: .neutral(verb.symbol), run: run,
                  key: key ?? verb.key, role: verb.role, verb: verb, isOn: isOn, help: help)
    }

    /// One that opens a short list of its own. Nil when there is nothing in it.
    init?(_ verb: AOMVerb, _ title: String? = nil, choices: [AOMBarAction]) {
        guard !choices.isEmpty else { return nil }
        self.init(id: verb.rawValue, title: title ?? verb.title, identity: .neutral(verb.symbol), run: {},
                  role: verb.role, verb: verb, choices: choices)
    }

    /// A line of such a list. `id`: for one the person has named, as another
    /// may be named too.
    static func choice(_ title: String, id: String? = nil, symbol: String = "", image: NSImage? = nil, isOn: Bool? = nil,
                       startsGroup: Bool = false, help: String? = nil,
                       run: @escaping @MainActor () -> Void) -> AOMBarAction {
        AOMBarAction(id: id ?? title, title: title, identity: .neutral(symbol), run: run,
                     isOn: isOn, startsGroup: startsGroup, help: help, image: image)
    }

    /// What a screen can do, in AOM's order: it says for each verb what it
    /// does, and nil for what it doesn't offer now. `only`: for the few that
    /// stand in a row, so that a row that is drawn doesn't work out all.
    static func list(only: Set<AOMVerb>? = nil, _ answer: (AOMVerb) -> AOMBarAction?) -> [AOMBarAction] {
        AOMVerb.allCases.compactMap { only?.contains($0) == false ? nil : answer($0) }
    }
}

extension View {
    /// The list as the menu of a right-click, of a ⌃-click and of VoiceOver's
    /// "show menu". It is asked for each time the menu opens, so a row that is
    /// only drawn works out nothing. Not on something inside another such view.
    /// - ring: the corners of the ring around what the menu is about, while it
    ///   is open; nil where it is plain to see.
    /// - isOpen: for a row, whose plate draws that ring.
    func aomActionMenu(ring: CGFloat? = nil, isOpen: Binding<Bool>? = nil,
                       _ actions: @escaping @MainActor () -> [AOMBarAction]) -> some View {
        modifier(AOMActionMenu(ring: ring, told: isOpen, actions: actions))
    }
}

/// AppKit's own menu, filled when it opens, as "…" is. SwiftUI asks for the
/// lines of its `contextMenu` once and keeps them while the view has nothing
/// new to draw: a card said "Copy" of itself after three had been chosen.
struct AOMActionMenu: ViewModifier {
    let ring: CGFloat?
    let told: Binding<Bool>?
    let actions: @MainActor () -> [AOMBarAction]
    @State private var isOpen = false
    @State private var opener = Opener()

    func body(content: Content) -> some View {
        content
            .overlay {
                AOMRightClick(opener: opener, actions: actions) { open in
                    isOpen = open
                    told?.wrappedValue = open
                }
                .accessibilityHidden(true)
            }
            .overlay {
                if isOpen, let ring {
                    RoundedRectangle(cornerRadius: ring, style: .continuous)
                        .strokeBorder(AOMColor.strongLine, lineWidth: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAction(.showMenu) { opener.open() }
    }

    /// VoiceOver has no pointer to open the menu at.
    @MainActor final class Opener {
        weak var view: AOMRightClick.Surface?
        func open() { DispatchQueue.main.async { [weak view] in view?.open() } }
    }
}

/// Lies over what the menu is about and hears nothing but the click that opens
/// it: every other click, the pointer and a drag are for what is under it.
struct AOMRightClick: NSViewRepresentable {
    let opener: AOMActionMenu.Opener
    let actions: @MainActor () -> [AOMBarAction]
    let onOpen: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Surface {
        let view = Surface(frame: .zero)
        opener.view = view
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.actions = actions
        view.onOpen = onOpen
        if opener.view !== view { opener.view = view }
    }

    final class Surface: NSView, NSMenuDelegate {
        var actions: @MainActor () -> [AOMBarAction] = { [] }
        var onOpen: @MainActor (Bool) -> Void = { _ in }

        /// In a panel that never takes the keys the first press has to count.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.window === window, AOMActionBarModel.opensMenu(event) else { return nil }
            // Words that are being typed have a menu of their own.
            if let text = window?.firstResponder as? NSTextView,
               text.visibleRect.contains(text.convert(event.locationInWindow, from: nil)) { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? { filled() }

        func open() {
            filled()?.popUp(positioning: nil, at: NSPoint(x: bounds.minX + AOMSpace.x2, y: bounds.midY), in: self)
        }

        private func filled() -> NSMenu? {
            let actions = actions()
            guard !actions.isEmpty else { return nil }
            let menu = AOMActionBarModel.menu("", actions)
            // The list and nothing else: no services at its end.
            menu.allowsContextMenuPlugIns = false
            menu.delegate = self
            return menu
        }

        func menuWillOpen(_ menu: NSMenu) { onOpen(true) }
        func menuDidClose(_ menu: NSMenu) { onOpen(false) }
    }
}

/// Lines for a button with words that opens a short list ("Pinned").
struct AOMActionLines: View {
    let actions: [AOMBarAction]

    var body: some View {
        ForEach(actions) { action in
            if AOMActionBarModel.hasLine(above: action, in: actions) { Divider() }
            item(action).disabled(!action.isEnabled)
        }
    }

    @ViewBuilder private func item(_ action: AOMBarAction) -> some View {
        if !action.choices.isEmpty {
            Menu { AOMActionLines(actions: action.choices) } label: { words(action) }
        } else if let isOn = action.isOn {
            Toggle(isOn: Binding(get: { isOn }, set: { _ in action.run() })) { words(action) }
        } else {
            Button(role: action.buttonRole) { action.run() } label: { words(action) }
        }
    }

    @ViewBuilder private func words(_ action: AOMBarAction) -> some View {
        if let image = action.image {
            Label { Text(action.title) } icon: { Image(nsImage: image) }
        } else if action.identity.symbol.isEmpty {
            Text(action.title)
        } else {
            Label(action.title, systemImage: action.identity.symbol)
        }
    }
}

/// The same list for VoiceOver (`.accessibilityActions`), which knows buttons
/// only: a list within the list is said with the name of what it is in.
struct AOMSpokenActions: View {
    let actions: @MainActor () -> [AOMBarAction]

    init(_ actions: @escaping @MainActor () -> [AOMBarAction]) { self.actions = actions }

    var body: some View {
        ForEach(Self.flat(actions())) { action in
            Button(action.title) { action.run() }
        }
    }

    static func flat(_ actions: [AOMBarAction]) -> [AOMBarAction] {
        actions.filter(\.isEnabled).flatMap { action -> [AOMBarAction] in
            guard !action.choices.isEmpty else { return action.fill == nil ? [action] : [] }
            return action.choices.filter(\.isEnabled).map { choice in
                AOMBarAction(id: action.id + "." + choice.id, title: "\(action.title): \(choice.title)\(choice.isOn == true ? ", on" : "")",
                             identity: choice.identity, run: choice.run)
            }
        }
    }
}

/// "…": every action, in the menu a right-click opens. It is AppKit's own
/// pull-down, filled when it is pressed. Its keys are there to be read and
/// belong to the list (`AOMBarAction.answers`): a menu that listened for them
/// itself would act on the row it was opened for last.
struct AOMActionsButton: View {
    /// "Clip Actions".
    let label: String
    let symbol: String
    let told: Binding<Bool>?
    let actions: @MainActor () -> [AOMBarAction]
    @State private var isOpen = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    /// `symbol`: for one action that opens a list of its own. `isOpen`: for a
    /// row that shows its buttons under the pointer only, so that they stay
    /// while the pointer is in the menu.
    init(_ label: String, symbol: String = "ellipsis", isOpen: Binding<Bool>? = nil,
         _ actions: @escaping @MainActor () -> [AOMBarAction]) {
        self.label = label
        self.symbol = symbol
        told = isOpen
        self.actions = actions
    }

    var body: some View {
        let lit = isEnabled && (hovering || isOpen)
        Image(systemName: symbol)
            .font(AOMFont.body.weight(.medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(lit ? AOMColor.text : AOMColor.textSecondary)
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .background(isOpen ? AOMFill.page(.pressed) : (lit ? AOMColor.rowHover : .clear), in: Circle())
            .accessibilityHidden(true)
            .overlay { AOMPullDown(label: label, isEnabled: isEnabled, isOpen: $isOpen, actions: actions) }
            .opacity(isEnabled ? 1 : AOMDim.off)
            .onHover { hovering = $0 }
            .onChange(of: isOpen) { _, open in told?.wrappedValue = open }
            .aomAnimation(.quick, value: hovering)
    }
}

/// Draws nothing: the symbol under it is SwiftUI's.
private struct AOMPullDown: NSViewRepresentable {
    let label: String
    let isEnabled: Bool
    @Binding var isOpen: Bool
    let actions: @MainActor () -> [AOMBarAction]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = Face(frame: .zero, pullsDown: true)
        button.isBordered = false
        button.autoenablesItems = false
        if let cell = button.cell as? NSPopUpButtonCell {
            cell.arrowPosition = .noArrow
            // The marks in the menu are the actions' own.
            cell.altersStateOfSelectedItem = false
        }
        // A pull-down keeps its first item for its own face.
        button.addItem(withTitle: "")
        button.menu?.delegate = context.coordinator
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.view = self
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
        guard button.toolTip != label else { return }
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
    }

    /// In a panel that never takes the keys the first press has to count.
    private final class Face: NSPopUpButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func draw(_ dirtyRect: NSRect) {}
    }

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var view: AOMPullDown
        init(_ view: AOMPullDown) { self.view = view }

        func menuNeedsUpdate(_ menu: NSMenu) {
            while menu.numberOfItems > 1 { menu.removeItem(at: 1) }
            AOMActionBarModel.fill(menu, view.actions())
        }

        /// While it is closed it has no keys at all.
        func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                                  action: UnsafeMutablePointer<Selector?>) -> Bool { false }

        func menuWillOpen(_ menu: NSMenu) { view.isOpen = true }
        func menuDidClose(_ menu: NSMenu) { view.isOpen = false }
    }
}

extension AOMBarAction {
    /// Whether a key that was pressed means this action. ⌫ alone does what ⌘⌫
    /// does in a list, where there is no text it could take away; a panel that
    /// has the keys while the pointer rests on it asks for them `exactly`.
    func answers(_ press: KeyEquivalent, _ modifiers: SwiftUI.EventModifiers, exactly: Bool = false) -> Bool {
        guard let key else { return false }
        let held = modifiers.intersection([.command, .shift, .option, .control])
        guard Self.letter(key.key) == Self.letter(press) else { return false }
        return key.modifiers == held || (!exactly && key.key == .delete && held.isEmpty)
    }

    /// ⌫ is U+0008 in a shortcut and U+007F in what is typed.
    private static func letter(_ key: KeyEquivalent) -> String {
        key.character == "\u{7F}" ? "\u{8}" : key.character.lowercased()
    }
}

extension [AOMBarAction] {
    /// The action a key means, for a list that has the keys. What can't be done
    /// now leaves the key alone.
    @MainActor
    func answer(_ press: KeyPress) -> Bool {
        let key = press.shortcutKey
        guard let action = first(where: { $0.answers(key, press.modifiers) }), action.isEnabled else { return false }
        action.run()
        return true
    }

    /// The one a key means in a panel that hears the keys from AppKit.
    /// `withOption`: those that ⌥ does the other way.
    @MainActor
    func meant(by event: NSEvent, withOption: Set<AOMVerb> = []) -> AOMBarAction? {
        guard let letter = AOMKeyLetter.of(event).first else { return nil }
        let press = KeyEquivalent(letter), held = SwiftUI.EventModifiers(event.modifierFlags)
        return first { action in
            action.answers(press, held, exactly: true)
                || held.contains(.option) && action.verb.map(withOption.contains) == true
                    && action.answers(press, held.subtracting(.option), exactly: true)
        }
    }
}

extension AOMActionBarModel {
    /// What the bar shows at once: the first ones, up to one that opens a list
    /// of its own. What takes things away never stands there alone, and Save
    /// As… waits in the menu while there is a Save.
    nonisolated static func direct(_ actions: [AOMBarAction], limit: Int) -> [AOMBarAction] {
        let hasSave = actions.contains { $0.verb == .save }
        return Array(actions.prefix { $0.isPlain && $0.buttonRole != .destructive }
            .filter { !(hasSave && $0.verb == .saveAs) }.prefix(limit))
    }

    nonisolated static func hasLine(above action: AOMBarAction, in actions: [AOMBarAction]) -> Bool {
        guard let index = actions.firstIndex(where: { $0.id == action.id }), index > 0 else { return false }
        return action.startsGroup || action.verb?.group != actions[index - 1].verb?.group
    }

    /// Whether a press asks for a menu.
    nonisolated static func opensMenu(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }

    /// The same list for a panel that AppKit asks for its menu.
    @MainActor
    static func menu(_ title: String, _ actions: [AOMBarAction]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        fill(menu, actions)
        return menu
    }

    @MainActor
    static func fill(_ menu: NSMenu, _ actions: [AOMBarAction]) {
        let row = actions.filter(\.inRow), hasRow = row.count > 1
        if hasRow {
            // AppKit's own row: its symbols take the arrow keys and say their names.
            let symbols = self.menu("", row.map { action in
                var action = action
                action.inRow = false
                action.help = action.title + (action.keysText.map { " (\($0))" } ?? "")
                return action
            })
            symbols.presentationStyle = .palette
            let item = NSMenuItem()
            item.submenu = symbols
            menu.addItem(item)
        }
        for action in actions where !(hasRow && action.inRow) {
            if hasLine(above: action, in: actions) { menu.addItem(.separator()) }
            let symbol = action.identity.symbol
            let item = QuickAccessMenuAction.item(action.title, symbol: symbol.isEmpty ? nil : symbol) { action.run() }
            if let image = action.image { item.image = image }
            if let key = action.key {
                item.keyEquivalent = key.key == .delete ? "\u{8}" : String(key.key.character)
                item.keyEquivalentModifierMask = NSEvent.ModifierFlags(key.modifiers)
            }
            if let isOn = action.isOn { item.state = isOn ? .on : .off }
            item.isEnabled = action.isEnabled
            item.toolTip = action.help
            if !action.choices.isEmpty {
                item.submenu = self.menu(action.title, action.choices)
            } else if let fill = action.fill {
                // Read when it opens: the apps that can open a file, with their icons.
                let filler = AOMMenuFiller { fill($0) }, submenu = NSMenu(title: action.title)
                submenu.delegate = filler
                item.representedObject = filler
                item.submenu = submenu
            }
            menu.addItem(item)
        }
    }
}

extension Array where Element == AOMBarAction {
    /// 9.4 (U17; Windows 11): the menu of a capture. What is done to it most
    /// often is a row of symbols, then come its open, convert and script lines,
    /// what AOM keeps of it, its window, and what takes it away.
    var asCaptureMenu: [AOMBarAction] {
        let row: Set<AOMVerb> = [.copy, .annotate, .editRecording, .save, .pinToScreen, .share], groups = [0, 1, 3, 2, 4, 5]
        let place = { (action: AOMBarAction) -> Int in
            action.inRow ? -1 : action.verb.flatMap { groups.firstIndex(of: $0.group) } ?? 0
        }
        return map { action in
            var action = action
            action.inRow = action.isPlain && action.verb.map(row.contains) == true
            return action
        }.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
    }
}

extension NSEvent.ModifierFlags {
    init(_ modifiers: SwiftUI.EventModifiers) {
        self = []
        if modifiers.contains(.command) { insert(.command) }
        if modifiers.contains(.shift) { insert(.shift) }
        if modifiers.contains(.option) { insert(.option) }
        if modifiers.contains(.control) { insert(.control) }
    }
}

extension SwiftUI.EventModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
    }
}

/// The end of a list row: up to two of its actions as symbols, and "…" with
/// all of them. `target`: whose they are, for the help ("Clip Actions").
struct AOMRowActions: View {
    let target: String
    /// The two that are used most, done to this row alone. One of them can
    /// open its short list.
    var symbols: [AOMBarAction] = []
    /// One of its lists is open.
    var isOpen: Binding<Bool>?
    /// The menu a right-click opens. In a row that is one of several chosen
    /// ones it is about all of them, and says how many.
    let actions: @MainActor () -> [AOMBarAction]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(symbols.prefix(2)) { action in
                if action.choices.isEmpty {
                    AOMIconButton(action.identity.symbol, label: action.title) { action.run() }
                        .disabled(!action.isEnabled)
                } else {
                    AOMActionsButton(action.title, symbol: action.identity.symbol, isOpen: isOpen) { action.choices }
                        .disabled(!action.isEnabled)
                }
            }
            AOMActionsButton(target + " Actions", isOpen: isOpen, actions)
        }
        .fixedSize()
    }
}

/// Whether a thing is among those being picked, on a plate of its own, so that
/// it reads on any picture. VoiceOver is told by the thing itself.
struct AOMPickMark: View {
    /// Nil: nothing is being picked.
    let isPicked: Bool?

    var body: some View {
        if let isPicked {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                .font(AOMFont.section)
                .symbolRenderingMode(.palette)
                .foregroundStyle(isPicked ? AOMColor.onAccent(AOMColor.accent) : AOMColor.textSecondary,
                                 isPicked ? AOMColor.accent : AOMColor.textSecondary)
                .background(AOMColor.raised, in: Circle())
                .accessibilityHidden(true)
        }
    }
}

/// The bar itself: what is chosen, the first of its actions, and "…" with the
/// rest in the same order. The main window has it at its foot, a floating
/// panel in its own.
struct AOMSelectionBar: View {
    let context: AOMBarContext
    /// How many of the actions stand in the bar.
    let limit: Int
    /// A narrow panel shows symbols; their words are in the help and the menu.
    var showsWords = true
    /// The window checks first that this is still what is chosen.
    var run: @MainActor (AOMBarAction) -> Void = { $0.run() }

    var body: some View {
        HStack(spacing: showsWords ? AOMSpace.x2 : 0) {
            leading
            Spacer(minLength: AOMSpace.x2)
            AOMBarActions(target: context.target, actions: context.actions, limit: limit, showsWords: showsWords, run: run)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(context.title ?? "Selection") actions")
    }

    private var leading: some View {
        HStack(spacing: showsWords ? AOMSpace.x2 : 0) {
            if let end = context.end {
                AOMIconButton("xmark.circle", label: "Deselect (Esc)") { end() }
            } else {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
            }
            Text(context.title ?? "Selection")
                .aomText(AOMFont.callout.weight(.semibold).monospacedDigit(), AOMColor.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .help([context.title ?? "Selection", context.details.aomMetaLine()].filter { !$0.isEmpty }.joined(separator: "\n"))
                .frame(minWidth: AOMSpace.x10, alignment: .leading)
                .layoutPriority(1)
            if !context.details.isEmpty, showsWords {
                ViewThatFits(in: .horizontal) {
                    ForEach((1...context.details.count).reversed(), id: \.self) { count in
                        Text(Array(context.details.prefix(count)).aomMetaLine())
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.text).lineLimit(1).fixedSize()
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
    }
}

/// The buttons of the bar: the first of the actions, and "…" with the rest of
/// them in the same order.
struct AOMBarActions: View {
    /// "Capture", for the help of "…".
    let target: String?
    let actions: [AOMBarAction]
    let limit: Int
    var showsWords = true
    var run: @MainActor (AOMBarAction) -> Void = { $0.run() }
    @Environment(\.aomBarCursor) private var cursor

    var body: some View {
        let direct = AOMActionBarModel.direct(actions, limit: limit)
        let rest = actions.filter { action in !direct.contains { $0.id == action.id } }.map(guarded)
        HStack(spacing: showsWords ? AOMSpace.x2 : 0) {
            ForEach(direct) { action in
                if showsWords {
                    AOMBarButton(title: action.title, symbol: action.identity.symbol, keys: action.keysText,
                                 primary: action.id == direct.first?.id, key: action.isBound ? action.key : nil,
                                 role: action.buttonRole, hasKeys: cursor == action.id) { run(action) }
                        .disabled(!action.isEnabled)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                        .onGeometryChange(for: Bool.self, of: { $0.size.width > 0 && $0.size.height > 0 }) { noteForPreview(action, isLaidOut: $0) }
#endif
                } else {
                    AOMIconButton(action.identity.symbol, label: action.title) { run(action) }
                        .disabled(!action.isEnabled)
                }
            }
            if !rest.isEmpty {
                AOMActionsButton(target.map { $0 + " Actions" } ?? "More Actions") { rest }
            }
        }
    }

    private func guarded(_ action: AOMBarAction) -> AOMBarAction {
        var checked = action
        checked.run = { run(action) }
        checked.choices = action.choices.map(guarded)
        return checked
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func noteForPreview(_ action: AOMBarAction, isLaidOut: Bool) {
        // 7.66: the list (the default) and the gallery both put Add to Paste
        // Stack among the bar's first three, and an unsaved picture its Save.
        if action.verb == .addToStack, AOMWorkbenchPreviewData.enabled,
           CommandLine.arguments.contains("--aom-preview-clipboard-selection") {
            AOMPreviewLayoutReport.note("Clipboard", ["selectedActionBar": isLaidOut])
        }
        if action.verb == .save, CapturePreviewSamples.isRequested,
           CommandLine.arguments.contains("--aom-preview-capture-selection") {
            AOMPreviewLayoutReport.note("Capture", ["singleUnsavedSelection": isLaidOut])
        }
    }
#endif
}
