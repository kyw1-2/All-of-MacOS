import SwiftUI

extension View {
    /// 7.30 (efficiency pass): runs `action` every `seconds` while the view
    /// is on screen and `active` is true.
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
        task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { break }
                action()
            }
        }
    }
}
