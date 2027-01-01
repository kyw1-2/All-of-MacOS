import AOMCore
import AppKit
import SwiftUI

/// Native AOM format. Each item runs an ordinary action sequence, so menus use
/// the same cancellation, validation and permissions as keyboard triggers.
/// A "slider" item (3.3.3, B06) drives a continuous value instead: its
/// position is the AOM value 0…1 fed through `valueBinding`.
struct FloatingMenuItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = "New item"
    var symbol = "bolt"
    var kind = "button" // button, variable, clock, slider
    var variableName = ""
    var actions: [TriggerAction] = []
    /// Slider items only. Optional, so archives without it still decode.
    var valueBinding: ContinuousValueBinding? = nil
}
struct FloatingMenuDefinition: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "My Menu"
    var columns = 2
    var staysOpen = false
    /// Optional for archives written before anchored menus were available.
    var placement: String? = nil // pointer, center, notch
    var items: [FloatingMenuItem] = [FloatingMenuItem()]

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...6).contains(columns), items.count <= 100,
              ["pointer", "center", "notch"].contains(placement ?? "pointer"),
              Set(items.map(\.id)).count == items.count else { throw MenuError.invalid }
        for item in items {
            guard Self.itemKinds.contains(item.kind), item.title.count <= 500,
                  item.actions.count <= 100 else { throw MenuError.invalid }
            if item.kind == "slider" {
                guard let binding = item.valueBinding, binding.mappingProblem == nil else { throw MenuError.invalid }
            }
            if ActionTree.problem(item.actions) != nil { throw MenuError.invalid }
            for action in item.actions {
                if ActionParameterValidation.problem(for: action) != nil { throw MenuError.invalid }
            }
        }
    }
    static let itemKinds = ["button", "clock", "variable", "slider"]
    enum MenuError: LocalizedError {
        case invalid
        case duplicateName(String)
        var errorDescription: String? {
            switch self {
            case .invalid:
                return "Use a name, 1–6 columns, up to 100 unique items, and valid actions. Item kind must be button, clock, variable, or slider; a slider needs a valid value target and ranges."
            case .duplicateName(let name):
                return "Another menu is already named “\(name)”. Automations open menus by name, so each needs its own."
            }
        }
    }
}

final class FloatingMenuStore: ObservableObject {
    static let shared = FloatingMenuStore()
    @Published private(set) var menus: [FloatingMenuDefinition]
    private let defaults: UserDefaults
    private let key = "AOMFloatingMenusV1"
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), data.count <= 4_194_304,
           let decoded = try? JSONDecoder().decode([FloatingMenuDefinition].self, from: data) {
            var ids = Set<UUID>()
            menus = Array(decoded.filter { (try? $0.validate()) != nil && ids.insert($0.id).inserted }.prefix(100))
            if menus.count != decoded.count { StoredPreference.preserve(key, in: defaults) }
        } else {
            menus = []
            StoredPreference.preserve(key, in: defaults)
        }
    }
    /// Names compare trimmed and case-insensitively, as `find` does.
    static func sameName(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(b.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    func save(_ menu: FloatingMenuDefinition) throws {
        try menu.validate()
        // Codex F09: two menus with one name made "show menu by name" open
        // whichever came first.
        if menus.contains(where: { $0.id != menu.id && Self.sameName($0.name, menu.name) }) {
            throw FloatingMenuDefinition.MenuError.duplicateName(menu.name)
        }
        var next = menus
        if let i = next.firstIndex(where: { $0.id == menu.id }) { next[i] = menu }
        else { guard next.count < 100 else { throw FloatingMenuDefinition.MenuError.invalid }; next.append(menu) }
        let data = try JSONEncoder().encode(next)
        guard data.count <= 4_194_304 else { throw FloatingMenuDefinition.MenuError.invalid }
        defaults.set(data, forKey: key); menus = next
    }
    func remove(_ id: UUID) {
        let next = menus.filter { $0.id != id }
        guard next.count != menus.count, let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: key)
        menus = next
    }
    /// 9.3 (U5): back where it was, unless another has taken its name since.
    @discardableResult func restore(_ menu: FloatingMenuDefinition, at index: Int) -> Bool {
        guard !menus.contains(where: { $0.id == menu.id || Self.sameName($0.name, menu.name) }) else { return false }
        // 9.6.2: within what is read back. One too many, and none was.
        var next = menus
        next.insert(menu, at: min(max(index, 0), next.count))
        guard next.count <= 100, let data = try? JSONEncoder().encode(next), data.count <= 4_194_304 else { return false }
        defaults.set(data, forKey: key)
        menus = next
        return true
    }
    /// By ID, or by a name only one menu has. Menus saved before 6.4.0 may
    /// share a name; such a name finds nothing (`isAmbiguous` says why), so
    /// an automation never opens the wrong one.
    func find(_ nameOrID: String) -> FloatingMenuDefinition? {
        if let byID = menus.first(where: { $0.id.uuidString.caseInsensitiveCompare(nameOrID) == .orderedSame }) { return byID }
        let named = menus.filter { Self.sameName($0.name, nameOrID) }
        return named.count == 1 ? named[0] : nil
    }

    func isAmbiguous(_ name: String) -> Bool { menus.filter { Self.sameName($0.name, name) }.count > 1 }

    /// `base`, or `base 2`, `base 3`… : the first name no other menu has.
    func uniqueName(_ base: String, excluding id: UUID? = nil) -> String {
        let taken = menus.filter { $0.id != id }.map(\.name)
        guard taken.contains(where: { Self.sameName($0, base) }) else { return base }
        var number = 2
        while taken.contains(where: { Self.sameName($0, "\(base) \(number)") }) { number += 1 }
        return "\(base) \(number)"
    }

}

/// What the open editor holds, for the question its window asks as it closes.
struct FloatingMenuEditorDraft {
    /// The menu's name while it has changes that aren't saved; nil without any.
    var unsaved: () -> String?
    /// False when it couldn't be saved; the editor then says why.
    var save: () -> Bool
}

/// 7.27: the controller is each window's delegate, so a panel or the editor
/// closed with its close button leaves `panels`/`editor` and drops its
/// SwiftUI content. They used to stay in memory, timelines still ticking.
final class FloatingMenuController: NSObject, NSWindowDelegate {
    static let shared = FloatingMenuController()
    private override init() { super.init() }
    private var panels: [UUID: NSPanel] = [:]
    private var editor: NSWindow?
    var draft: FloatingMenuEditorDraft?

    /// 9.3.1: choosing another menu asked about unsaved changes, and closing
    /// the window threw them away without a word.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === editor, let draft, let name = draft.unsaved() else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(name)”?"
        alert.informativeText = "This menu has changes that aren't saved yet."
        for title in AnnotationClosePrompt.buttons { alert.addButton(withTitle: title) }
        alert.buttons[1].keyEquivalent = "d"
        alert.buttons[1].keyEquivalentModifierMask = .command
        alert.beginSheetModal(for: sender) { [weak sender] response in
            MainActor.assumeIsolated {
                let choice = AnnotationClosePrompt.choice(for: response)
                switch choice {
                case .save: if draft.save() { sender?.close() }
                case .dontSave: sender?.close()
                case .cancel: break
                }
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === editor { editor = nil; draft = nil }
        for (id, panel) in panels where panel === window { panels[id] = nil }
        // After this event, so SwiftUI is not torn down inside its own close.
        DispatchQueue.main.async { window.contentView = nil }
    }
    @discardableResult func show(_ nameOrID: String) -> Bool {
        guard let menu = FloatingMenuStore.shared.find(nameOrID), (try? menu.validate()) != nil else { return false }
        panels.removeValue(forKey: menu.id)?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: max(FloatingMenuMetrics.panelMinWidth, CGFloat(menu.columns) * 150), height: 240),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.title = menu.name; panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.applyCaptureVisibilityPreference()
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: FloatingMenuView(menu: menu, run: { [weak self] item in
            if !menu.staysOpen { self?.panels.removeValue(forKey: menu.id)?.close() }
            ActionExecutor.executeActions(item.actions)
        }))
        // Nonactivating panels keep the target application focused for keyboard/window actions.
        let pointer = NSEvent.mouseLocation
        let frame = NSScreen.containing(pointer)?.visibleFrame ?? .zero
        let origin: NSPoint
        switch menu.placement {
        case "notch": origin = NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 4)
        case "center": origin = NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2)
        default: origin = NSPoint(x: pointer.x, y: pointer.y - panel.frame.height)
        }
        panel.setFrameOrigin(NSPoint(x: max(frame.minX, min(origin.x, frame.maxX - panel.frame.width)),
                                    y: max(frame.minY, min(origin.y, frame.maxY - panel.frame.height))))
        panels[menu.id] = panel; panel.orderFrontRegardless(); return true
    }
    func hideAll() { panels.values.forEach { $0.close() }; panels.removeAll() }
    func edit() {
        if let editor { AOMOverlayActivation.present(editor); return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: FloatingMenuMetrics.editorSize),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Floating Menus & Widgets"; window.isReleasedWhenClosed = false
        window.delegate = self
        window.applyCaptureVisibilityPreference()
        window.contentView = NSHostingView(rootView: FloatingMenuEditor())
        window.center(); editor = window; AOMOverlayActivation.present(window)
    }
}

/// Sizes the floating menu panel and editor use that no token covers.
enum FloatingMenuMetrics {
    static let panelMinWidth: CGFloat = 230
    static let panelMinHeight: CGFloat = 120
    static let editorSize = NSSize(width: 900, height: 620)
    static let jsonHeight: CGFloat = 180
}

// MARK: - Slider widget (3.3.3, B06)

/// Apart from the class: actions call that from their own queue, and it would
/// be the main actor's with this.
extension FloatingMenuController: AOMUnsavedWork {
    func unsavedWork(in window: NSWindow) -> String? { window === editor ? draft?.unsaved() : nil }
}
