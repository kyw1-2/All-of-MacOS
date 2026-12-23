import AppKit

/// A menu that is filled each time it opens: always up to date, and nothing is
/// made for a menu nobody opens.
@MainActor
final class AOMOpeningMenu: NSMenu, NSMenuDelegate {
    private let fill: @MainActor (NSMenu) -> Void

    init(title: String = "", fill: @escaping @MainActor (NSMenu) -> Void) {
        self.fill = fill
        super.init(title: title)
        autoenablesItems = false
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("made in code") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        removeAllItems()
        fill(self)
    }
}
