import SwiftUI

extension View {
    /// 7.30 (efficiency pass): runs `action` every `seconds` while the view's
    /// window can be seen and `active` is true, and at once when the window
    /// is back in sight.
    ///
    /// Replaces `.onReceive(Timer.publish(…).autoconnect())` written in
    /// `body`: that built a new run-loop timer on every redraw (so a view that
    /// redrew more often than the interval never fired) and kept waking while
    /// it had nothing to do. This is one task per view identity, cancelled
    /// when the view goes away or `active` turns false.
    ///
    /// Main-window pages use `aomVisibleTask` (it also pauses while the page
    /// or window is hidden); this is for panels, sheets and windows outside
    /// the page host.
    public func aomEvery(_ seconds: Double, while active: Bool = true,
                  perform action: @escaping @MainActor () -> Void) -> some View {
        modifier(AOMEvery(seconds: seconds, active: active, action: action))
    }
}

/// 9.2 (re-review 13-22): it went on in a window behind others, in a minimized
/// one and on a locked screen, each time at an exact moment. macOS may now
/// join a fifth of the interval with other work.
private struct AOMEvery: ViewModifier {
    let seconds: Double
    let active: Bool
    let action: @MainActor () -> Void
    @State private var isSeen = false
    @State private var wasHidden = false

    func body(content: Content) -> some View {
        content
            .aomOnWindowVisibilityChange { seen in
                if !seen { wasHidden = true }
                isSeen = seen
            }
            // A visible session can switch cadence without becoming inactive.
            .task(id: active && isSeen ? seconds : nil) {
                guard active, isSeen else { return }
                if wasHidden { wasHidden = false; action() }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 5)) } catch { return }
                    action()
                }
            }
    }
}
