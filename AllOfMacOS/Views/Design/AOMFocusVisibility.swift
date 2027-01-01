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

    /// Tab, ← → ↓ ↑, Home, End, Page Up, Page Down, and F6, which goes to
    /// the window's next part (9.6.2).
    static let navigationKeys: Set<UInt16> = [48, 123, 124, 125, 126, 115, 119, 116, 121, 97]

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
    /// Selected objects use neutral ink. The edge is quieter while
    /// searching or when the window is inactive.
    func aomObjectCard(selected: Bool = false, dimSelection: Bool = false,
                       radius: CGFloat = AOMRadius.card) -> some View {
        modifier(AOMObjectCard(selected: selected, dimSelection: dimSelection, radius: radius))
    }
}

struct AOMObjectCard: ViewModifier {
    var selected: Bool
    var dimSelection: Bool
    var radius: CGFloat
    @State private var hovering = false
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.aomContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .clipShape(shape)
            .background { AOMCardFill(shape: shape, fill: hovering ? AOMColor.groupHover : AOMColor.object) }
            .overlay {
                if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
            }
            .overlay {
                // 7.66 (redesign): 2 pt, 1 pt off the edge (3 pt, 4 pt off
                // before) — the selection marks the object, not the page.
                if selected {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .strokeBorder(activeState == .inactive || dimSelection ? AOMColor.openTick : AOMColor.text, lineWidth: 2)
                        .padding(-3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onHover { inside in withAnimation(AOMMotion.quick) { hovering = inside } }
    }
}

/// macOS puts the cursor in a window's first field and selects what it holds.
/// Where that is the name of something saved, a stray key would replace it.
private struct AOMStartsUnfocused: NSViewRepresentable {
    final class Probe: NSView {
        private weak var watched: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watched { NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: watched) }
            watched = window
            guard let window else { return }
            if window.isKeyWindow { becameKey() } else {
                NotificationCenter.default.addObserver(self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: window)
            }
        }

        /// Once: coming back from another app keeps the cursor where it was.
        @objc private func becameKey() {
            guard let window = watched else { return }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            DispatchQueue.main.async { [weak window] in
                guard let window, (window.firstResponder as? NSText)?.isFieldEditor == true else { return }
                window.makeFirstResponder(nil)
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe(frame: .zero) }
    func updateNSView(_ view: Probe, context: Context) {}
}

extension View {
    /// Nothing is being typed in when the window opens; Tab still goes to the first field.
    func aomStartsUnfocused() -> some View { background(AOMStartsUnfocused().accessibilityHidden(true)) }
}
