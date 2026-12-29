import AOMCore
import AppKit
import SwiftUI
import Combine

// MARK: - Navigation history

/// Back and Forward in the toolbar. Only these two buttons observe the
/// history, so recording a page change redraws them, not the shell. They
/// also follow the selected page, which keeps the Back/Forward help current.
struct AOMHistoryButtons: View {
    let appState: AppState
    @ObservedObject private var history = AOMNavigationHistory.shared
    @ObservedObject private var navigation: AOMNavigation

    init(appState: AppState) {
        self.appState = appState
        navigation = appState.navigation
    }

    var body: some View {
        // Availability can stay true through many visits. Observe page changes
        // here so both the next target and the spoken hint stay current.
        let page = navigation.selected.title
        Button { history.goBack(appState) } label: {
            Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly)
        }
        .disabled(!history.canGoBack)
        .accessibilityHint(history.backTarget.map { "From \(page) to \($0.title)" } ?? "")
        .help(history.backTarget.map { "Back to \($0.title) (⌘[). Right-click for earlier pages." } ?? "Back (⌘[)")
        .contextMenu { AOMHistoryPaths(appState: appState, direction: .back) }
        Button { history.goForward(appState) } label: {
            Label("Forward", systemImage: "chevron.right").labelStyle(.iconOnly)
        }
        .disabled(!history.canGoForward)
        .accessibilityHint(history.forwardTarget.map { "From \(page) to \($0.title)" } ?? "")
        .help(history.forwardTarget.map { "Forward to \($0.title) (⌘]). Right-click for later pages." } ?? "Forward (⌘])")
        .contextMenu { AOMHistoryPaths(appState: appState, direction: .forward) }
    }
}

/// Back and Forward through the pages (Finder's Go menu, System Settings'
/// View menu): every page change is recorded, at most 50, and ⌘[ / ⌘] and
/// the toolbar chevrons walk it. A change made by Back or Forward itself is
/// not recorded again.
///
/// Only `canGoBack` and `canGoForward` are published, and only when they
/// change, so recording an ordinary page change publishes nothing.
@MainActor
final class AOMNavigationHistory: ObservableObject {
    static let shared = AOMNavigationHistory()
    static let limit = 50

    private(set) var backStack: [AOMMainTab] = [] { didSet { publishAvailability() } }
    private(set) var forwardStack: [AOMMainTab] = [] { didSet { publishAvailability() } }
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// The page Back or Forward is about to select.
    private var pending: AOMMainTab?
    private var visit: UInt64 = 0

    var backTarget: AOMMainTab? { backStack.last }
    var forwardTarget: AOMMainTab? { forwardStack.last }

    private func publishAvailability() {
        if canGoBack == backStack.isEmpty { canGoBack = !backStack.isEmpty }
        if canGoForward == forwardStack.isEmpty { canGoForward = !forwardStack.isEmpty }
    }

    /// Called for every page change.
    func record(from old: AOMMainTab, to new: AOMMainTab) {
        guard old != new else { return }
        visit &+= 1
        if pending == new {
            pending = nil
            return
        }
        pending = nil
        var back = backStack
        back.append(old)
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        backStack = back
        if !forwardStack.isEmpty { forwardStack.removeAll() }
    }

    /// The next page change to `tab` is not a visit (launch restore).
    func skipRecording(_ tab: AOMMainTab) { pending = tab }

    /// Pops the page Back goes to; the caller selects it.
    func back(from current: AOMMainTab) -> AOMMainTab? {
        guard let target = backStack.popLast() else { return nil }
        forwardStack.append(current)
        pending = target
        return target
    }

    func forward(from current: AOMMainTab) -> AOMMainTab? {
        guard let target = forwardStack.popLast() else { return nil }
        backStack.append(current)
        pending = target
        return target
    }

    enum Direction { case back, forward }

    struct Destination: Identifiable {
        let id: AOMMainTab
        fileprivate let source: AOMMainTab
        fileprivate let direction: Direction
        fileprivate let visit: UInt64
    }

    /// One entry per destination, nearest visit first. Do not flatten or
    /// deduplicate the underlying trail: Forward must retrace every step.
    func destinations(from source: AOMMainTab, direction: Direction) -> [Destination] {
        var seen: Set<AOMMainTab> = [source]
        let path = direction == .back ? backStack : forwardStack
        return path.reversed().compactMap { tab in
            guard seen.insert(tab).inserted else { return nil }
            return Destination(id: tab, source: source, direction: direction, visit: visit)
        }
    }

    /// A menu may outlive a visit, even if the current page looks identical.
    /// Transfer the skipped entries without rendering any intermediate page.
    @discardableResult
    func jump(_ destination: Destination, in appState: AppState) -> Bool {
        let current = appState.selectedMainTab
        guard pending == nil, destination.visit == visit, current == destination.source,
              current != destination.id else { return false }
        let goingBack = destination.direction == .back
        let path = goingBack ? backStack : forwardStack
        guard let index = path.lastIndex(of: destination.id) else { return false }
        let skipped = [current] + Array(path.dropFirst(index + 1).reversed())
        let rest = Array(path.prefix(index))
        if goingBack {
            backStack = rest
            forwardStack += skipped
        } else {
            forwardStack = rest
            backStack += skipped
        }
        pending = destination.id
        appState.selectedMainTab = destination.id
        return true
    }

    func goBack(_ appState: AppState) {
        if let target = back(from: appState.selectedMainTab) { appState.selectedMainTab = target }
    }

    func goForward(_ appState: AppState) {
        if let target = forward(from: appState.selectedMainTab) { appState.selectedMainTab = target }
    }
}
