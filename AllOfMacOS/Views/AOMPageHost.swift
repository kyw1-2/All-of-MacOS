import AOMCore
import AppKit
import Combine
import SwiftUI

/// The main window's pages. A page is built the first time it is selected
/// and then kept: switching back shows it again instead of rebuilding it.
///
/// Every visited page stays in one `ZStack` with a fixed identity (no `if`,
/// no changing `.id`), so its state survives. Each page gets its own
/// `AOMPageActivity` once; a page change flips two of those objects instead
/// of giving any page a new environment. The selected page is visible and
/// hit-testable; the others are hidden (`AOMPageHiding`), inert and keep the
/// size they last had while selected, so resizing the window lays out the
/// selected page only. Page order never changes (no `zIndex`): hidden pages
/// neither draw nor take clicks, and reordering re-inserts AppKit views.
struct AOMPageHost<Page: View>: View {
    @ObservedObject private var navigation = AOMNavigation.shared
    @ObservedObject private var ahead = AOMPageAhead.shared
    /// Pages in the order they were first selected.
    @State private var visited: [AOMMainTab] = []
    /// Selection order, most recent last (for `live`).
    @State private var recent: [AOMMainTab] = []
    @State private var memory = AOMPageHostMemory()
    private let page: (AOMMainTab) -> Page

    init(@ViewBuilder page: @escaping (AOMMainTab) -> Page) {
        self.page = page
    }

    /// The visited pages after selecting `tab`: appended on its first
    /// selection, otherwise unchanged, so no page ever moves in the list.
    nonisolated static func visiting(_ tab: AOMMainTab, after visited: [AOMMainTab]) -> [AOMMainTab] {
        visited.contains(tab) ? visited : visited + [tab]
    }

    /// How many pages stay built (5.1). Every live page is laid out again
    /// whenever the window is shown, made key or resized: with all twelve
    /// alive, reopening the window stalled the main thread about 230 ms
    /// (debug build) against about 70 ms with one. A page built from
    /// scratch costs 300–450 ms (release), far more than the 10–20 ms each
    /// live page adds to a reopen, so five stay: Back/Forward and the pages
    /// you move between stay instant, and the reopen cost is bounded.
    nonisolated static var keepAlive: Int { AOMPageRetention.keepAlive }

    /// The live pages after selecting `tab`, given the selection order
    /// (`recent`, most recent last): `visiting`, minus the least recently
    /// selected pages beyond `keepAlive`. The remaining pages keep their
    /// order, so no live page is re-inserted.
    nonisolated static func live(selecting tab: AOMMainTab, after visited: [AOMMainTab],
                                 recent: [AOMMainTab], limit: Int = keepAlive) -> [AOMMainTab] {
        var pages = visiting(tab, after: visited)
        guard pages.count > limit else { return pages }
        let order = recent.filter { $0 != tab } + [tab]
        let ranked = pages.sorted { (order.lastIndex(of: $0) ?? -1) < (order.lastIndex(of: $1) ?? -1) }
        let evicted = Set(ranked.prefix(pages.count - limit))
        pages.removeAll { evicted.contains($0) }
        return pages
    }

    /// The pages with the one built ahead of its choice at the end, where a
    /// chosen page is added too: it keeps its place, and so all it holds.
    nonisolated static func with(_ ahead: AOMMainTab?, _ pages: [AOMMainTab]) -> [AOMMainTab] {
        ahead.map { visiting($0, after: pages) } ?? pages
    }

    /// 9.3.1: a window that has been out of sight for a while keeps the page it
    /// is on, with what was typed and searched there. The others are built
    /// again when they are chosen, as those beyond `keepAlive` are; all five
    /// stayed in memory until AOM quit, the window closed or not.
    @MainActor private func letGoOfOtherPages() async {
        try? await Task.sleep(for: AOMPageRetention.outOfSight)
        guard !Task.isCancelled, !navigation.windowVisible else { return }
        let kept = visited.filter { $0 == navigation.selected || AOMPageRetention.holds($0) }
        guard kept.count < visited.count else { return }
        for page in visited where !kept.contains(page) { memory.sizes[page] = nil }
        recent.removeAll { !kept.contains($0) }
        visited = kept
        ahead.live = Set(kept)
    }

    var body: some View {
        let selected = navigation.selected
        // The new page is in the list from the first render of the switch;
        // `visited` catches up in `onChange` with the same order.
        let pages = Self.with(ahead.page, Self.live(selecting: selected, after: visited, recent: recent))
        GeometryReader { proxy in
            let live = proxy.size
            ZStack(alignment: .topLeading) {
                ForEach(pages, id: \.self) { tab in
                    let active = tab == selected
                    let size = active ? live : (memory.sizes[tab] ?? live)
                    // The same chain for every page; only the values differ.
                    page(tab)
                        .frame(width: size.width, height: size.height)
                        .environment(\.aomPageActivity, navigation.activity(for: tab))
                        .environment(\.aomPageTab, tab)
                        .opacity(AOMPageHiding.current.opacity(active: active))
                        .offset(x: AOMPageHiding.current.offset(active: active))
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                }
            }
            .frame(width: live.width, height: live.height, alignment: .topLeading)
            .onChange(of: live, initial: true) { _, size in
                memory.live = size
                memory.sizes[navigation.selected] = size
            }
        }
        .background(AOMPageFocusProbe(memory: memory))
        // Pictures are taken of windows CI may keep behind another one.
        .aomOnWindowVisibilityChange { visible in
            guard !PresetManager.isUIPreview else { return }
            navigation.windowVisible = visible
            memory.lettingGo?.cancel()
            memory.lettingGo = visible ? nil : Task { await letGoOfOtherPages() }
        }
        .onChange(of: selected, initial: true) { _, tab in
            var order = recent.filter { $0 != tab }
            order.append(tab)
            recent = order
            let next = Self.live(selecting: tab, after: visited, recent: order)
            for page in visited where !next.contains(page) { memory.sizes[page] = nil }
            if next != visited { visited = next }
            ahead.live = Set(next)
            memory.sizes[tab] = memory.live
            memory.resignHiddenFocus()
        }
    }
}

/// 9.5.3: the page whose sidebar row the pointer rests on. It is built then,
/// out of sight, so that a press only has to show it; building it with the
/// press took 300 to 450 ms. One page at a time, and gone after a while if it
/// isn't chosen.
@MainActor
final class AOMPageAhead: ObservableObject {
    static let shared = AOMPageAhead()
    /// A pointer on its way past the rows builds nothing.
    static let rest: Duration = .milliseconds(120)
    static let kept: Duration = .seconds(20)

    @Published private(set) var page: AOMMainTab?
    /// The pages that are built anyway (not published: only asked here).
    var live: Set<AOMMainTab> = [] {
        didSet { if let page, live.contains(page) { drop() } }
    }
    private var under: AOMMainTab?
    private var resting: Task<Void, Never>?
    private var leaving: Task<Void, Never>?

    /// Rows tell in any order: the next one may be entered before this is left.
    func pointer(isOn row: AOMMainTab, _ inside: Bool) {
        guard inside || under == row else { return }
        resting?.cancel()
        under = inside ? row : nil
        guard inside, page != row, !live.contains(row) else { return }
        resting = after(Self.rest) { [weak self] in self?.build(row) }
    }

    func build(_ row: AOMMainTab) {
        guard !live.contains(row) else { return }
        if page != row { page = row }
        leaving?.cancel()
        leaving = after(Self.kept) { [weak self] in self?.drop() }
    }

    private func drop() {
        leaving?.cancel()
        if page != nil { page = nil }
    }

    private func after(_ time: Duration, _ next: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: time)
            if !Task.isCancelled { next() }
        }
    }
}

/// How many main-window pages stay built (see `AOMPageHost.live`).
enum AOMPageRetention {
    /// 7.37 (B1): an isolated preview may keep fewer (`--aom-preview-keep-alive 1`
    /// builds the page again on every switch, for profiling one page's build).
    static let keepAlive: Int = {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        let args = ProcessInfo.processInfo.arguments
        if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-keep-alive"), args.indices.contains(index + 1),
           let value = Int(args[index + 1]), (1...5).contains(value) {
            return value
        }
        #endif
        return 5
    }()

    /// How long the window is out of sight before the other pages go.
    static let outOfSight: Duration = .seconds(300)

    /// Pages whose search field has words in it: they stay, so that the words do.
    @MainActor private static var searched: Set<AOMMainTab> = []

    @MainActor static func holds(_ tab: AOMMainTab) -> Bool { searched.contains(tab) }

    @MainActor static func note(search: String, in tab: AOMMainTab) {
        if search.isEmpty { searched.remove(tab) } else { searched.insert(tab) }
    }
}

extension View {
    /// A page with a search stays built while the window is out of sight.
    func aomKeepsPage(_ tab: AOMMainTab, searching words: String) -> some View {
        onChange(of: words, initial: true) { _, words in AOMPageRetention.note(search: words, in: tab) }
            .onDisappear { AOMPageRetention.note(search: "", in: tab) }
    }
}

/// How a page kept alive behind the selected one is hidden. Isolated previews
/// can compare them (`--aom-preview-hide opacity|offset`).
enum AOMPageHiding {
    /// Fully transparent in place.
    case opacity
    /// Opaque, moved out of the window by a transform on the page root.
    case offset

    static let current: AOMPageHiding = {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-hide"),
              args.indices.contains(index + 1), args[index + 1] == "offset" else { return .opacity }
        return .offset
    }()

    static let offscreenDistance: CGFloat = 100_000

    func opacity(active: Bool) -> Double { self == .opacity && !active ? 0 : 1 }
    func offset(active: Bool) -> CGFloat { self == .offset && !active ? Self.offscreenDistance : 0 }
}

/// What the host remembers without re-rendering: the live size, each page's
/// size when it was last selected, and the view that locates the host in
/// its window.
@MainActor
final class AOMPageHostMemory {
    /// Waits while the window is out of sight.
    var lettingGo: Task<Void, Never>?
    var live: CGSize = .zero
    var sizes: [AOMMainTab: CGSize] = [:]
    weak var probe: NSView?

    /// A page that was hidden keeps no keyboard focus: typing, Delete and
    /// Escape must not reach a page you cannot see. Focus elsewhere (the
    /// sidebar, the toolbar, the diagnostics drawer) stays.
    func resignHiddenFocus() {
        guard let probe, let window = probe.window, let responder = window.firstResponder as? NSView else { return }
        // The detail column: the probe's ancestor that sits in the split view.
        var column: NSView? = probe
        while let view = column, !(view.superview is NSSplitView) { column = view.superview }
        guard let column, responder.isDescendant(of: column) else { return }
        var focused: NSView = responder
        if let editor = responder as? NSText, editor.isFieldEditor, let field = editor.delegate as? NSView {
            focused = field
        }
        let host = probe.convert(probe.bounds, to: nil)
        let rect = focused.convert(focused.bounds, to: nil)
        // SwiftUI's own focus sits on the hosting view, which covers the host.
        guard rect.contains(host) || host.contains(NSPoint(x: rect.midX, y: rect.midY)) else { return }
        window.makeFirstResponder(nil)
    }
}

private struct AOMPageFocusProbe: NSViewRepresentable {
    let memory: AOMPageHostMemory

    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe(frame: .zero)
        memory.probe = view
        return view
    }

    func updateNSView(_ view: Probe, context: Context) { memory.probe = view }
}

// MARK: - Page modifiers

// Every modifier here reads the page's `AOMPageActivity` from the
// environment (a reference that never changes for a page) and observes it in
// its own small modifier, so a page change re-renders these leaves, never the
// page body they are attached to.

extension View {
    /// The page's toolbar items, shown only while the page is selected. The
    /// condition sits inside the toolbar builder, so the page itself never
    /// changes identity.
    func aomPageToolbar<C: ToolbarContent>(@ToolbarContentBuilder _ content: () -> C) -> some View {
        let items = content()
        return modifier(AOMActivityReader { AOMPageToolbar(items: items, activity: $0) })
    }

    /// Work bounded by the page being selected: `onActivate` runs when the
    /// view appears on the selected page or its page becomes selected;
    /// `onDeactivate` when the page is hidden or the view disappears. With a
    /// `minimumInterval`, an activation that comes sooner than that after the
    /// last `onActivate` skips it (the values it refreshes are still fresh).
    func aomPageLifecycle(minimumInterval: TimeInterval = 0, onActivate: @escaping () -> Void,
                          onDeactivate: @escaping () -> Void = {}) -> some View {
        modifier(AOMActivityReader {
            AOMPageLifecycle(minimumInterval: minimumInterval, onActivate: onActivate,
                             onDeactivate: onDeactivate, activity: $0)
        })
    }

    /// `aomOnWindowVisibilityChange`, and also false while the page is
    /// hidden behind another one.
    func aomOnPageVisibilityChange(_ changed: @escaping (Bool) -> Void) -> some View {
        modifier(AOMActivityReader { AOMPageVisibility(changed: changed, activity: $0) })
    }

    /// A task that runs while its page is selected and its window is on
    /// screen, cancelled when either ends and started again on return.
    func aomVisibleTask(_ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(AOMVisiblePageTask(id: 0, action: action))
    }

    /// `aomVisibleTask`, also started again when `id` changes.
    func aomVisibleTask<ID: Equatable>(id: ID, _ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(AOMVisiblePageTask(id: id, action: action))
    }

    /// A key equivalent only the selected page claims: hidden pages stay in
    /// the window, and `allowsHitTesting(false)` does not stop shortcuts.
    func aomShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        aomShortcut(SwiftUI.KeyboardShortcut(key, modifiers: modifiers))
    }

    func aomShortcut(_ shortcut: SwiftUI.KeyboardShortcut) -> some View {
        modifier(AOMActivityReader { AOMPageShortcut(shortcut: shortcut, activity: $0) })
    }

    /// `focusedSceneValue` while the page is selected, nil while it is hidden.
    func aomPageFocusedSceneValue<T>(_ keyPath: WritableKeyPath<FocusedValues, T?>, _ value: T) -> some View {
        modifier(AOMActivityReader { AOMPageFocusedSceneValue(keyPath: keyPath, value: value, activity: $0) })
    }

    /// Edit ▸ Delete for the page, only while it is selected.
    func aomPageDeleteCommand(perform action: @escaping () -> Void) -> some View {
        modifier(AOMActivityReader { AOMPageDeleteCommand(action: action, activity: $0) })
    }

    /// A sheet driven by shared state (AppState) that only the selected page
    /// presents.
    func aomPageSheet<Sheet: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Sheet) -> some View {
        modifier(AOMActivityReader { AOMPageSheet(isPresented: isPresented, sheet: content, activity: $0) })
    }
}

/// Hands the environment's activity object to a modifier that observes it.
private struct AOMActivityReader<Inner: ViewModifier>: ViewModifier {
    let inner: (AOMPageActivity) -> Inner
    @Environment(\.aomPageActivity) private var activity

    func body(content: Content) -> some View {
        content.modifier(inner(activity))
    }
}

private struct AOMPageToolbar<Items: ToolbarContent>: ViewModifier {
    let items: Items
    @ObservedObject var activity: AOMPageActivity

    func body(content: Content) -> some View {
        content
            .aomButtonDefaults()
            .toolbar {
                if activity.isActive { items }
            }
            // Toolbar items take the styles set round the page, and the soft
            // button's fill would sit inside the system's own glass capsule.
            .buttonStyle(.automatic)
            .menuStyle(.automatic)
    }
}

private struct AOMPageShortcut: ViewModifier {
    let shortcut: SwiftUI.KeyboardShortcut
    @ObservedObject var activity: AOMPageActivity

    func body(content: Content) -> some View {
        content.keyboardShortcut(activity.isActive ? shortcut : nil)
    }
}

private struct AOMPageFocusedSceneValue<T>: ViewModifier {
    let keyPath: WritableKeyPath<FocusedValues, T?>
    let value: T
    @ObservedObject var activity: AOMPageActivity

    func body(content: Content) -> some View {
        content.focusedSceneValue(keyPath, activity.isActive ? value : nil)
    }
}

private struct AOMPageDeleteCommand: ViewModifier {
    let action: () -> Void
    @ObservedObject var activity: AOMPageActivity

    func body(content: Content) -> some View {
        content.onDeleteCommand(perform: activity.isActive ? action : nil)
    }
}

private struct AOMPageSheet<Sheet: View>: ViewModifier {
    let isPresented: Binding<Bool>
    let sheet: () -> Sheet
    @ObservedObject var activity: AOMPageActivity

    func body(content: Content) -> some View {
        content.aomSheet(isPresented: Binding(get: { activity.isActive && isPresented.wrappedValue },
                                           set: { isPresented.wrappedValue = $0 }),
                      content: sheet)
    }
}

/// When a page last refreshed something, so selecting it again soon after
/// can skip a refresh whose values are still fresh. Plain storage: keep it in
/// `@State` and writing it never re-renders.
final class AOMRefreshClock {
    private(set) var last: Date?

    /// Seconds until a refresh every `interval` is due again (0 when due).
    func remaining(of interval: TimeInterval, now: Date = Date()) -> TimeInterval {
        guard let last else { return 0 }
        return max(0, interval - now.timeIntervalSince(last))
    }

    func mark(_ now: Date = Date()) { last = now }
}

/// Plain storage: reading it never re-renders.
private final class AOMPageActivityState {
    var onScreen = false
    var running = false
    var lastActivation: Date?
    var windowVisible = false
    var reported: Bool?
}

private struct AOMPageLifecycle: ViewModifier {
    let minimumInterval: TimeInterval
    let onActivate: () -> Void
    let onDeactivate: () -> Void
    @ObservedObject var activity: AOMPageActivity
    @State private var state = AOMPageActivityState()

    func body(content: Content) -> some View {
        content
            .onAppear { state.onScreen = true; update(activity.isActive) }
            .onDisappear { state.onScreen = false; update(activity.isActive) }
            .onChange(of: activity.isActive) { _, now in update(now) }
    }

    private func update(_ active: Bool) {
        let running = state.onScreen && active
        guard running != state.running else { return }
        state.running = running
        guard running else { onDeactivate(); return }
        let now = Date()
        if let last = state.lastActivation, now.timeIntervalSince(last) < minimumInterval { return }
        state.lastActivation = now
        onActivate()
    }
}

private struct AOMPageVisibility: ViewModifier {
    let changed: (Bool) -> Void
    @ObservedObject var activity: AOMPageActivity
    @State private var state = AOMPageActivityState()

    func body(content: Content) -> some View {
        content
            .aomOnWindowVisibilityChange { visible in
                state.windowVisible = visible
                report(activity.isActive)
            }
            .onChange(of: activity.isActive) { _, now in report(now) }
    }

    private func report(_ active: Bool) {
        let visible = active && state.windowVisible
        guard state.reported != visible else { return }
        state.reported = visible
        changed(visible)
    }
}

private struct AOMVisiblePageTask<ID: Equatable>: ViewModifier {
    let id: ID
    let action: @MainActor () async -> Void
    @State private var visible = false

    private struct Key: Equatable {
        let visible: Bool
        let id: ID
    }

    func body(content: Content) -> some View {
        content
            .aomOnPageVisibilityChange { visible = $0 }
            .task(id: Key(visible: visible, id: id)) {
                guard visible else { return }
                await action()
            }
    }
}

// MARK: - Observation

/// Shared models a page observes, forwarded only while the page is selected
/// and its window can be seen. A page kept alive behind another one, or in a
/// closed window, would otherwise re-render on every change (Insights on every
/// gesture detection, Capture on every recording second); it re-renders once
/// when it is back if anything changed.
@MainActor
final class AOMPageObservation: ObservableObject {
    private var subscriptions: [AnyCancellable] = []
    private var active = true
    private var missed = false

    init(_ sources: [AnyPublisher<Void, Never>]) {
        subscriptions = sources.map { source in
            source.sink { [weak self] in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.sourceWillChange() }
                } else {
                    DispatchQueue.main.async { self?.sourceWillChange() }
                }
            }
        }
    }

    private func sourceWillChange() {
        if active { objectWillChange.send() } else { missed = true }
    }

    private var following: (activity: AOMPageActivity, subscription: AnyCancellable)?

    /// Forwards while `activity` is active. The subscription is synchronous,
    /// so a page that missed changes re-renders in the same update that
    /// selects it, and no view observes the flag for this.
    func follow(_ activity: AOMPageActivity) {
        guard following?.activity !== activity else { return }
        following = (activity, activity.live.sink { [weak self] live in
            MainActor.assumeIsolated { self?.setActive(live) }
        })
    }

    func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if value, missed {
            missed = false
            objectWillChange.send()
        }
    }
}

extension ObservableObject where ObjectWillChangePublisher.Failure == Never {
    /// Every change, as `AOMPageObservation` takes it.
    var aomChanges: AnyPublisher<Void, Never> {
        objectWillChange.map { _ in () }.eraseToAnyPublisher()
    }
}

extension View {
    /// Keeps `observation` forwarding while this view's page is selected.
    func aomObserving(_ observation: AOMPageObservation) -> some View {
        modifier(AOMPageObserving(observation: observation))
    }
}

private struct AOMPageObserving: ViewModifier {
    let observation: AOMPageObservation
    @Environment(\.aomPageActivity) private var activity

    func body(content: Content) -> some View {
        content.onAppear { observation.follow(activity) }
    }
}

// MARK: - Timelines

/// `.periodic(from:by:)` that stops after its first entry while `paused`, so
/// a hidden page's clock does not redraw it; unpausing starts again from now.
struct AOMPageSchedule: TimelineSchedule {
    let interval: TimeInterval
    let paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(upcoming: startDate, interval: interval, paused: paused)
    }

    struct Entries: Sequence, IteratorProtocol {
        var upcoming: Date?
        let interval: TimeInterval
        let paused: Bool

        mutating func next() -> Date? {
            guard let date = upcoming else { return nil }
            upcoming = paused ? nil : date.addingTimeInterval(interval)
            return date
        }
    }
}

extension TimelineSchedule where Self == AOMPageSchedule {
    static func aomPeriodic(by interval: TimeInterval, paused: Bool) -> AOMPageSchedule {
        AOMPageSchedule(interval: interval, paused: paused)
    }
}

/// `TimelineView(.periodic(from: .now, by: interval))` that pauses while its
/// page or its window is hidden. Only this view follows the page's activity.
struct AOMPageTimeline<Content: View>: View {
    let interval: TimeInterval
    let content: (TimelineViewDefaultContext) -> Content
    @Environment(\.aomPageActivity) private var activity

    init(every interval: TimeInterval, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
        self.interval = interval
        self.content = content
    }

    var body: some View {
        AOMPageTimelineBody(interval: interval, content: content, activity: activity)
    }
}

private struct AOMPageTimelineBody<Content: View>: View {
    let interval: TimeInterval
    let content: (TimelineViewDefaultContext) -> Content
    let activity: AOMPageActivity
    @State private var live = true

    var body: some View {
        TimelineView(.aomPeriodic(by: interval, paused: !live), content: content)
            .onReceive(activity.live) { if live != $0 { live = $0 } }
    }
}
