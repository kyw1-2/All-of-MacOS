import Foundation

@MainActor
public final class AOMOverlayCoordinator {
    public static let shared = AOMOverlayCoordinator()

    public enum Surface: Hashable {
        case launcher, clipboardShelf, captureShelf, menuBarPanel, windowSwitcher, dropShelf
    }

    public struct Presentation: Equatable {
        public let surface: Surface
        fileprivate let id = UUID()
    }

    /// 7.37 (C3): where a controller keeps its showing's presentation. It
    /// holds the one `present` hands to `show` and releases it when the
    /// panel starts to close for any reason — Esc, a click outside, an
    /// action — so `activeSurface` is nil while nothing is shown. A close
    /// that comes after another surface (or a newer showing) took over
    /// releases an old presentation, which `didDismiss` ignores.
    public struct Slot {
        public private(set) var presentation: Presentation?

        public mutating func hold(_ presentation: Presentation) { self.presentation = presentation }

        @MainActor public mutating func release(in coordinator: AOMOverlayCoordinator) {
            guard let presentation else { return }
            self.presentation = nil
            coordinator.didDismiss(presentation)
        }

        @MainActor public mutating func release() { release(in: AOMOverlayCoordinator.shared) }

        public init(presentation: Presentation? = nil) { self.presentation = presentation }
    }

    private var active: (presentation: Presentation, dismiss: () -> Void)?
    private var latestRequest: UUID?
    public var activeSurface: Surface? { active?.presentation.surface }

    /// Call before showing a panel. The dismiss closure must hide it synchronously.
    /// Capture the presentation in that showing's close callback.
    public func present(_ surface: Surface, dismiss: @escaping () -> Void,
                 show: (Presentation) -> Void) {
        if let current = active, current.presentation.surface == surface {
            show(current.presentation)
            return
        }
        let next = Presentation(surface: surface)
        latestRequest = next.id
        let previous = active
        active = nil
        previous?.dismiss()
        guard latestRequest == next.id else { return }
        active = (next, dismiss)
        show(next)
    }

    public func didDismiss(_ presentation: Presentation) {
        if active?.presentation == presentation { active = nil }
    }

    public func dismissAll() {
        latestRequest = nil
        let previous = active
        active = nil
        previous?.dismiss()
    }
}
