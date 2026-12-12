import AppKit
import SwiftUI

/// 7.46: AOM's own focus ring follows the keyboard, as the system's does.
///
/// On macOS 14 `focusable()` takes focus on a click, so clicking the clip
/// gallery, a capture tile or the action bar focused it and AOM drew its 3 pt
/// accent ring every time — "a blue border on everything I click". The ring
/// now shows only while the last input was a navigation key (Tab, the arrows,
/// Home/End, Page Up/Down); any click hides it again. Selection is shown by
/// the item's own highlight, never by this ring.
final class AOMFocusVisibility: ObservableObject {
    static let shared = AOMFocusVisibility()

    @Published private(set) var keyboardDriven = false
    private var monitor: Any?

    /// Tab, ← → ↓ ↑, Home, End, Page Up, Page Down.
    static let navigationKeys: Set<UInt16> = [48, 123, 124, 125, 126, 115, 119, 116, 121]

    private init() {
        // Local monitor: AOM's own windows only, never another app's keys.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            if let next = Self.visibility(keyCode: event.type == .keyDown ? event.keyCode : nil,
                                          mouseDown: event.type != .keyDown),
               next != self?.keyboardDriven {
                self?.keyboardDriven = next
            }
            return event
        }
    }

    /// Pure: true shows the ring (a navigation key), false hides it (a
    /// click), nil leaves it as it is (typing, shortcuts).
    static func visibility(keyCode: UInt16?, mouseDown: Bool) -> Bool? {
        if mouseDown { return false }
        if let keyCode, navigationKeys.contains(keyCode) { return true }
        return nil
    }
}

/// The ring itself: shown for a focused view only while the keyboard drives.
struct AOMFocusRingModifier: ViewModifier {
    let isFocused: Bool
    let radius: CGFloat
    @ObservedObject private var visibility = AOMFocusVisibility.shared

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused && visibility.keyboardDriven {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(AOMColor.focusRing, lineWidth: 3)
                    .padding(-2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
