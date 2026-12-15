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

// MARK: - Object cards (7.46)

extension View {
    /// 7.46 (DESIGN.md "Calm canvas, real objects"): the card of an object —
    /// a clip, a capture, a tile. `AOMColor.object` with a hairline and a soft
    /// shadow that lifts on hover; a selected card gets a 2 pt accent ring
    /// just outside its edge (7.66; 3 pt before), grey while the window is inactive or `dimSelection`
    /// (the search field has the keyboard). No scale, ever.
    func aomObjectCard(selected: Bool = false, dimSelection: Bool = false,
                       radius: CGFloat = AOMRadius.object) -> some View {
        modifier(AOMObjectCard(selected: selected, dimSelection: dimSelection, radius: radius))
    }
}

struct AOMObjectCard: ViewModifier {
    var selected: Bool
    var dimSelection: Bool
    var radius: CGFloat
    @State private var hovering = false
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        content
            .clipShape(shape)
            .background {
                shape.fill(AOMColor.object)
                    .shadow(color: .black.opacity(dark ? (hovering ? 0.42 : 0.28) : (hovering ? 0.11 : 0.05)),
                            radius: hovering ? 10 : 3, y: hovering ? 4 : 1)
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline,
                                   lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .overlay {
                // 7.66 (redesign): 2 pt, 1 pt off the edge (3 pt, 4 pt off
                // before) — the selection marks the object, not the page.
                if selected {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .strokeBorder(activeState == .inactive || dimSelection ? AOMColor.textTertiary : AOMColor.accent,
                                      lineWidth: 2)
                        .padding(-3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onHover { inside in withAnimation(AOMMotion.quick) { hovering = inside } }
    }
}
