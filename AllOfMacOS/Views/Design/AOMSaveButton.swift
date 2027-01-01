import AppKit
import SwiftUI

/// 9.3 (U6): how changes are kept, the same in every place.
///
/// - A switch or a choice: at once. A text field: when it loses the focus.
/// - Fields that only make sense together (a server and its address): with this
///   button, on a sheet that keeps nothing until it is pressed.
///
/// It is never dim. Pressed too early, it says what is missing and goes there.
/// The other words are Revert (to what was saved last), Restore Defaults (to
/// how it came) and Done (everything is saved already).
struct AOMSaveButton: View {
    struct Missing {
        let message: String
        var go: @MainActor () -> Void = {}
    }

    let title: String
    /// What has to be there first, the most important at the start.
    let missing: [Missing]
    /// Nil: ⌘S isn't it either, the sheet has text of several lines.
    var key: SwiftUI.KeyboardShortcut? = .defaultAction
    let save: @MainActor () -> Void
    @State private var asked: String?

    init(_ title: String = "Save", missing: [Missing], key: SwiftUI.KeyboardShortcut? = .defaultAction, save: @escaping @MainActor () -> Void) {
        (self.title, self.missing, self.key, self.save) = (title, missing, key, save)
    }

    /// Said once the button was pressed, until it is there.
    static func said(_ asked: String?, missing: [Missing]) -> String? {
        asked.flatMap { asked in missing.contains { $0.message == asked } ? asked : nil }
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if let said = Self.said(asked, missing: missing) {
                Text(said)
                    .aomText(AOMFont.callout, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.trailing)
            }
            Button(title) {
                guard let first = missing.first else { return save() }
                asked = first.message
                first.go()
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: first.message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
            .keyboardShortcut(key)
            .aomPrimaryButton()
        }
    }
}

extension String {
    /// Nothing but spaces counts as nothing.
    var aomIsBlank: Bool { allSatisfy { $0.isWhitespace || $0.isNewline } }

    /// Whether every word of a search stands in it, in any order.
    func aomHasWords(of query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { localizedStandardContains($0) }
    }
}
