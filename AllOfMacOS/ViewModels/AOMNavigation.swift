import AOMCore
import Combine
import Foundation
import SwiftUI

/// The selected main-window page, on its own publisher.
///
/// `AppState.selectedMainTab` forwards here, so a page change re-renders only
/// the views that observe this object (the page host, the sidebar, the title
/// and Back/Forward) instead of everything that observes AppState, including
/// the App's scene graph.
@MainActor
final class AOMNavigation: ObservableObject {
    static let shared = AOMNavigation(history: .shared, persistsLastPage: MainWindow.persistsLastPage)

    /// Recorded and persisted here, before any view renders the change, so
    /// Back/Forward read the new history in the same update and recording
    /// needs no second render pass.
    @Published var selected: AOMMainTab = .home {
        didSet {
            guard selected != oldValue else { return }
            visit &+= 1
            history?.record(from: oldValue, to: selected)
            if persistsLastPage { UserDefaults.standard.set(selected.rawValue, forKey: MainWindow.lastPageKey) }
            // A page that is kept comes with the press. One that has to be
            // built comes a frame later, so the sidebar and the title answer
            // first and the pages passed on the way are never built (9.9).
            if windowVisible, isKept?(selected) == false {
                let ticket = visit
                Self.afterFrame { [weak self] in
                    guard let self, visit == ticket, selected != shown else { return }
                    objectWillChange.send()
                    show(selected)
                }
            } else {
                show(selected)
            }
        }
    }

    /// The page the window draws: `selected`, or for a frame the one before it.
    /// Not published by itself: with the press, `selected` has already told
    /// the views, and once is enough; a frame later it is told by hand.
    private(set) var shown: AOMMainTab = .home
    /// Goes up with every page chosen, so a request from before is known.
    private(set) var visit: UInt64 = 0
    /// Whether the page host still has the page. Without a host, a page is
    /// shown at once.
    var isKept: ((AOMMainTab) -> Bool)?

    private func show(_ tab: AOMMainTab) {
        guard tab != shown else { return }
        // In the same transaction, so the leaves that observe these flip in
        // the render that shows the new page.
        activities[shown]?.setActive(false)
        activities[tab]?.setActive(true)
        shown = tab
    }

    /// Once what was changed so far has been drawn.
    private static func afterFrame(_ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private var activities: [AOMMainTab: AOMPageActivity] = [:]

    /// The page's activity flag, created on the first request (the page host
    /// asks once, when it builds the page) and the same object afterwards.
    func activity(for tab: AOMMainTab) -> AOMPageActivity {
        if let existing = activities[tab] { return existing }
        let activity = AOMPageActivity(isActive: tab == shown, windowVisible: windowVisible)
        activities[tab] = activity
        return activity
    }

    /// 9.0 (survey 08-3): whether the main window can be seen. Closed,
    /// minimised or covered, its selected page stops following shared models
    /// and clocks, which is how a menu bar app spends most of its day.
    var windowVisible = true {
        didSet {
            guard windowVisible != oldValue else { return }
            for activity in activities.values { activity.setWindowVisible(windowVisible) }
        }
    }

    private let history: AOMNavigationHistory?
    private let persistsLastPage: Bool

    /// Tests pass their own history (or none) and never persist.
    init(history: AOMNavigationHistory?, persistsLastPage: Bool) {
        self.history = history
        self.persistsLastPage = persistsLastPage
    }
}

// MARK: - Page activity

/// Whether a main-window page is the selected one. Each page gets its own
/// object once and keeps it, so a page change never gives a page subtree a
/// new environment; only the small views that observe the object re-render.
/// Changed on the main thread only (by `AOMNavigation`).
final class AOMPageActivity: ObservableObject, @unchecked Sendable {
    /// Everything outside the main window's page host: Settings, sheets,
    /// panels, previews and tests behave as an always-selected page.
    static let alwaysActive = AOMPageActivity(isActive: true)

    @Published private(set) var isActive: Bool
    /// Selected, and in a window that can be seen: what observations and
    /// clocks follow. The window's chrome (toolbar items, shortcuts, sheets)
    /// follows `isActive`, which a covered window keeps. A subject of its own,
    /// so showing or hiding the window re-renders none of the page's leaves.
    let live: CurrentValueSubject<Bool, Never>
    private var windowVisible: Bool
    // Async actions keep a ticket so a leave-and-return invalidates an old request.
    private(set) var generation: UInt64 = 0

    init(isActive: Bool, windowVisible: Bool = true) {
        self.isActive = isActive
        self.windowVisible = windowVisible
        live = CurrentValueSubject(isActive && windowVisible)
    }

    /// Publishes only when the value changes.
    func setActive(_ value: Bool) {
        guard value != isActive, self !== Self.alwaysActive else { return }
        generation &+= 1
        isActive = value
        updateLive()
    }

    func setWindowVisible(_ value: Bool) {
        guard value != windowVisible, self !== Self.alwaysActive else { return }
        windowVisible = value
        updateLive()
    }

    private func updateLive() {
        let next = isActive && windowVisible
        if live.value != next { live.send(next) }
    }
}

private struct AOMPageActivityKey: EnvironmentKey {
    static let defaultValue = AOMPageActivity.alwaysActive
}

extension EnvironmentValues {
    /// The page's activity flag: read it in closures (`isActive`) without
    /// observing it, or observe it in a small leaf view.
    var aomPageActivity: AOMPageActivity {
        get { self[AOMPageActivityKey.self] }
        set { self[AOMPageActivityKey.self] = newValue }
    }
}
