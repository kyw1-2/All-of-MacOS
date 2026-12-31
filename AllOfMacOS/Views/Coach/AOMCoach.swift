import AOMCore
import AppKit
import SwiftUI

// 8.16 (feature spec N02): Show Me Where. A command found in the Launcher
// can point at its control in the window: AOM opens the page, scrolls the
// control into view and draws a ring 6 pt outside it, with a note saying
// what it is and its shortcut. Nothing is pressed and the pointer never
// moves (Atlassian spotlight, Spectrum coach marks, the macOS Help menu's
// arrow, NN/g on instructional overlays). A course walks 3–6 such steps.

/// One control the coach can point at.
struct AOMCoachSpot: Identifiable, Equatable {
    let id: String
    let title: String
    /// The page it is on; `nil` for the window's own chrome (sidebar, toolbar).
    let page: AOMMainTab?
    let detail: String
    var shortcut: String? = nil
    var keywords: String = ""

    var place: String { page?.title ?? "Window" }
}

/// A short walk through several spots.
struct AOMCoachCourse: Identifiable, Equatable {
    let id: String
    let title: String
    let summary: String
    let steps: [String]
}

enum AOMCoachCatalog {
    static let spots: [AOMCoachSpot] = [
        .init(id: "shell.launcher", title: "Open Launcher", page: nil,
              detail: "Search apps, files, clipboard items and every AOM command.", keywords: "launcher palette search 런처"),
        .init(id: "shell.settings", title: "Settings", page: nil,
              detail: "Every module's options, permissions and shortcuts.", shortcut: "⌘,", keywords: "settings preferences 설정"),
        .init(id: "home.setupGuide", title: "Setup Guide", page: nil,
              detail: "Permissions and first steps, one at a time.", keywords: "guide tutorial setup 가이드"),
        .init(id: "shell.pause", title: "AOM On or Off", page: nil,
              detail: "Stops gestures, shortcuts and snapping until you turn it on again.", keywords: "pause stop switch 일시정지"),
        .init(id: "home.customize", title: "Customize Today", page: .home,
              detail: "Adds your quick actions, recent items and more under Today's lists and the day.", keywords: "customize quick actions cards 빠른 꾸미기"),
        .init(id: "clipboard.saveHistory", title: "Save History", page: .clipboard,
              detail: "Turns clipboard history on or off. Pausing keeps what is saved.", keywords: "history pause 기록"),
        .init(id: "clipboard.openShelf", title: "Open Shelf", page: .clipboard,
              detail: "The clipboard shelf over any app, with your pinboards.", keywords: "shelf panel 선반"),
        .init(id: "clipboard.searchScope", title: "Search Scope", page: .clipboard,
              detail: "Search the whole history or the selected pinboard.", keywords: "search scope 검색"),
        .init(id: "clipboard.meaning", title: "Search by Meaning", page: .clipboard,
              detail: "Finds items by what they are about, not only their words.", keywords: "semantic meaning 의미"),
        .init(id: "clipboard.runbooks", title: "Runbooks", page: .clipboard,
              detail: "Saved Paste Stacks with step names, run again in the same order.", keywords: "runbook stack sequence 런북"),
        // 8.17: Paste Recipe Studio (U01) and Clip Notes & Tags (U02).
        .init(id: "clipboard.recipes", title: "Paste Recipes", page: .clipboard,
              detail: "Stack rewrite steps, try them on sample text, and give an app a recipe of its own.",
              keywords: "recipe paste as transform clean 레시피 변환"),
        .init(id: "clipboard.tags", title: "Tags and Notes", page: .clipboard,
              detail: "Your tags with their counts. Search tag:receipt or note:refund.",
              keywords: "tag note label memo 태그 메모"),
        .init(id: "capture.tools", title: "Capture Tools", page: .capture,
              detail: "Area, window, full screen, scrolling and recording.", keywords: "screenshot capture record 캡처"),
        .init(id: "audio.mixing", title: "App Mixing", page: .audio,
              detail: "Per-app volume, balance and effects on or off.", keywords: "volume mixer audio 볼륨"),
        .init(id: "audio.signal", title: "Signal Path", page: .audio,
              detail: "What the selected app's sound passes through, in order. Click a block to go to its control.",
              keywords: "signal path eq effects chain 신호"),
        .init(id: "tiling.saved", title: "Saved Windows and Scenes", page: .snapping,
              detail: "Window layouts you saved, scenes and the window switcher.", keywords: "layouts scenes switcher 레이아웃"),
        .init(id: "tiling.profiles", title: "Display Profiles", page: .snapping,
              detail: "Save or switch layouts for each display arrangement.", keywords: "display profiles monitors 디스플레이"),
        .init(id: "automation.inputs", title: "Filter by Input", page: .gestures,
              detail: "Show only trackpad, keyboard, mouse or other triggers.", keywords: "filter input trigger gesture 필터"),
        .init(id: "folderRules.toggle", title: "Folder Rules On or Off", page: .folderRules,
              detail: "Starts or stops watching your folders.", keywords: "folder rules watch 규칙"),
        .init(id: "textActions.bar", title: "Bar and Apps", page: .textActions,
              detail: "Where the Selection Bar appears and which apps it skips.", keywords: "text selection bar apps 텍스트"),
        .init(id: "activity.filter", title: "Filter Activity", page: .insights,
              detail: "Find runs of an input or automation by name.", keywords: "activity filter statistics 통계"),
        .init(id: "files.leftPane", title: "Left Pane", page: .files,
              detail: "Drag files to the other pane to copy them; hold ⌘ to move.", keywords: "files dual pane 파일"),
        .init(id: "files.rightPane", title: "Right Pane", page: .files,
              detail: "Hold a dragged file over a folder to open it, then drop inside.", keywords: "files dual pane spring 파일"),
        .init(id: "files.chooseFolder", title: "Choose Folder", page: .files,
              detail: "Pick the folder a pane shows.", keywords: "folder choose 폴더"),
    ]

    static let courses: [AOMCoachCourse] = [
        .init(id: "course.clipboard", title: "Clipboard Basics",
              summary: "History, the shelf, search and runbooks",
              steps: ["clipboard.saveHistory", "clipboard.openShelf", "clipboard.searchScope", "clipboard.runbooks"]),
        .init(id: "course.pasteYourWay", title: "Paste Your Way",
              summary: "Recipes, tags and notes, and runbooks",
              steps: ["clipboard.recipes", "clipboard.tags", "clipboard.runbooks"]),
        .init(id: "course.firstDay", title: "First Day with AOM",
              summary: "The Launcher, the guide, pausing and Settings",
              steps: ["shell.launcher", "home.setupGuide", "shell.pause", "shell.settings"]),
        .init(id: "course.files", title: "Files Side by Side",
              summary: "Two panes, folders and copying between them",
              steps: ["files.leftPane", "files.rightPane", "files.chooseFolder"]),
    ]

    static func spot(_ id: String) -> AOMCoachSpot? { spots.first { $0.id == id } }

    /// Every step of a course is a spot in the catalog, and courses are 2–6 steps.
    static var isConsistent: Bool {
        Set(spots.map(\.id)).count == spots.count
            && courses.allSatisfy { course in (2...6).contains(course.steps.count) && course.steps.allSatisfy { spot($0) != nil } }
    }
}

/// Where the ring and its note go, in the window's coordinates (origin top
/// left). Pure, for tests: the ring is 6 pt outside the control, the note
/// sits below it when there is room and above it otherwise, inside the window.
enum AOMCoachLayout {
    static let ringOutset: CGFloat = 6
    static let ringWidth: CGFloat = 3
    static let gap: CGFloat = 10
    static let margin: CGFloat = 12

    static func ring(around target: CGRect) -> CGRect {
        target.insetBy(dx: -ringOutset, dy: -ringOutset)
    }

    static func note(size: CGSize, ring: CGRect?, in window: CGSize) -> CGPoint {
        guard let ring else {
            return CGPoint(x: (window.width - size.width) / 2, y: (window.height - size.height) / 2)
        }
        var x = ring.midX - size.width / 2
        x = min(max(margin, x), max(margin, window.width - size.width - margin))
        let below = ring.maxY + gap
        let above = ring.minY - gap - size.height
        let y: CGFloat
        if below + size.height <= window.height - margin { y = below }
        else if above >= margin { y = above }
        else { y = max(margin, window.height - size.height - margin) }
        return CGPoint(x: x, y: y)
    }

    /// What VoiceOver says for a step.
    static func announcement(step: Int, of count: Int, title: String, available: Bool) -> String {
        let place = count > 1 ? "Coach, step \(step) of \(count)" : "Coach"
        return "\(place), target \(title)\(available ? "" : ", unavailable right now")"
    }
}

// MARK: - Anchors

extension View {
    /// Marks this control as a place the coach can point at.
    func aomCoachAnchor(_ id: String) -> some View { modifier(AOMCoachAnchorModifier(id: id)) }
}

private struct AOMCoachAnchorModifier: ViewModifier {
    let id: String
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.background(AOMCoachProbe(id: id, enabled: isEnabled).allowsHitTesting(false).accessibilityHidden(true))
    }
}

private struct AOMCoachProbe: NSViewRepresentable {
    let id: String
    let enabled: Bool

    func makeNSView(context: Context) -> AOMCoachProbeView {
        let view = AOMCoachProbeView()
        view.anchorID = id
        view.enabled = enabled
        return view
    }

    func updateNSView(_ view: AOMCoachProbeView, context: Context) {
        // It is listed when it gets its window; a page that is drawn again
        // listed all its controls again (9.2, re-review 06-29).
        guard view.anchorID != id || view.enabled != enabled else { return }
        view.anchorID = id
        view.enabled = enabled
        AOMCoachRegistry.shared.register(view)
    }
}

final class AOMCoachProbeView: NSView {
    var anchorID = ""
    var enabled = true
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { MainActor.assumeIsolated { AOMCoachRegistry.shared.register(self) } }
    }
}

@MainActor
final class AOMCoachRegistry {
    static let shared = AOMCoachRegistry()
    private final class Weak { weak var view: AOMCoachProbeView?; init(_ view: AOMCoachProbeView) { self.view = view } }
    private var probes: [String: [Weak]] = [:]

    func register(_ view: AOMCoachProbeView) {
        var list = (probes[view.anchorID] ?? []).filter { $0.view != nil && $0.view !== view }
        list.append(Weak(view))
        probes[view.anchorID] = list
    }

    /// The anchor's view that is on screen now: in a visible window, with a
    /// size, not hidden, and not moved out of its window (a kept page).
    func visibleView(_ id: String) -> AOMCoachProbeView? {
        (probes[id] ?? []).compactMap(\.view).last { view in
            guard view.anchorID == id, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor,
                  view.bounds.width > 1, view.bounds.height > 1,
                  let content = window.contentView else { return false }
            // A kept page hidden by offset sits 100 000 pt outside its window;
            // a control merely scrolled out of view is scrolled back in.
            let frame = view.convert(view.bounds, to: content)
            return content.bounds.insetBy(dx: -20_000, dy: -20_000).intersects(frame) && Self.isOpaque(view)
        }
    }

    /// A page kept alive behind the selected one is fully transparent.
    private static func isOpaque(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let node = current {
            if node.alphaValue < 0.01 { return false }
            if let layer = node.layer, layer.opacity < 0.01 { return false }
            current = node.superview
        }
        return true
    }
}

// MARK: - Controller

@MainActor
final class AOMCoachController: ObservableObject {
    static let shared = AOMCoachController()

    struct Step: Equatable {
        let spot: AOMCoachSpot
        let index: Int
        let count: Int
        let courseTitle: String?
        /// The control's ring in the window (top-left origin); `nil` when it
        /// could not be found on screen.
        var ring: CGRect?
        var available: Bool
    }

    @Published private(set) var step: Step?
    private var spots: [AOMCoachSpot] = []
    private var courseTitle: String?
    private var index = 0
    private var ringWindow: NSWindow?
    private var notePanel: NSPanel?
    private weak var host: NSWindow?
    private var hostFrame: CGRect = .zero
    private var keyMonitor: Any?
    private var followTimer: Timer?
    private var presentGeneration = 0

    var isActive: Bool { step != nil }

    func show(_ spotID: String) {
        guard let spot = AOMCoachCatalog.spot(spotID) else { return }
        begin([spot], title: nil)
    }

    func start(_ course: AOMCoachCourse) {
        begin(course.steps.compactMap(AOMCoachCatalog.spot), title: course.title)
    }

    func next() {
        guard index + 1 < spots.count else { end(); return }
        index += 1
        present()
    }

    func back() {
        guard index > 0 else { return }
        index -= 1
        present()
    }

    func retry() { present() }

    func end() {
        presentGeneration &+= 1
        followTimer?.invalidate(); followTimer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        let windows = [ringWindow, notePanel as NSWindow?].compactMap { $0 }
        for window in windows {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
        }
        // 9.3.1: they are made again for the next walk, not kept behind the
        // window until AOM quits. The note's own button may be what ends it,
        // so its views go once that is done.
        ringWindow = nil
        notePanel = nil
        host = nil
        if !windows.isEmpty { DispatchQueue.main.async { windows.forEach { $0.contentView = nil } } }
        step = nil
        spots = []
    }

    private func begin(_ list: [AOMCoachSpot], title: String?) {
        guard !list.isEmpty else { return }
        end()
        spots = list
        courseTitle = title
        index = 0
        installKeys()
        present()
    }

    private func present() {
        presentGeneration &+= 1
        let generation = presentGeneration
        let spot = spots[index]
        if let page = spot.page { AppDelegate.current?.showMainWindow(on: page) } else { AppDelegate.current?.showMainWindow() }
        // Pages build on demand; wait up to 2 s for the control to appear.
        Task { @MainActor in
            var view: AOMCoachProbeView?
            for _ in 0..<40 {
                guard generation == presentGeneration else { return }
                if let found = AOMCoachRegistry.shared.visibleView(spot.id) {
                    view = found; break
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard generation == presentGeneration else { return }
            view?.scrollToVisible(view?.bounds ?? .zero)
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard generation == presentGeneration else { return }
            place(spot, view: view)
            // No window to show it in (9.3.1): the keys and the timer would stay for nothing.
            guard step != nil else { end(); return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: AOMCoachLayout.announcement(step: index + 1, of: spots.count, title: spot.title,
                                                          available: step?.available ?? false),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
            follow()
        }
    }

    private func place(_ spot: AOMCoachSpot, view: AOMCoachProbeView?) {
        let window = view?.window ?? AppDelegate.current?.mainWindowForCoach
        guard let window, let content = window.contentView else { return }
        var ring: CGRect?
        if let view {
            let frame = view.convert(view.bounds, to: content)
            // contentView is flipped in SwiftUI windows? Normalise to top-left.
            let topLeft = content.isFlipped ? frame : CGRect(x: frame.minX, y: content.bounds.height - frame.maxY,
                                                             width: frame.width, height: frame.height)
            ring = AOMCoachLayout.ring(around: topLeft)
        }
        let next = Step(spot: spot, index: index, count: spots.count, courseTitle: courseTitle,
                        ring: ring, available: view?.enabled ?? false)
        // The follow timer re-measures; only a change redraws or moves anything.
        guard next != step || host !== window || window.frame != hostFrame else { return }
        step = next
        hostFrame = window.frame
        layoutWindows(over: window)
    }

    private func layoutWindows(over window: NSWindow) {
        guard let content = window.contentView else { return }
        let contentFrame = window.convertToScreen(content.convert(content.bounds, to: nil))
        if host !== window {
            for child in [ringWindow, notePanel as NSWindow?].compactMap({ $0 }) { child.parent?.removeChildWindow(child) }
            host = window
        }
        let ringWindow = self.ringWindow ?? makeRingWindow()
        ringWindow.setFrame(contentFrame, display: true)
        if ringWindow.parent == nil { window.addChildWindow(ringWindow, ordered: .above) }
        let panel = notePanel ?? makeNotePanel()
        if let hosting = panel.contentView as? NSHostingView<AOMCoachNote> {
            let size = hosting.fittingSize
            let origin = AOMCoachLayout.note(size: size, ring: step?.ring, in: contentFrame.size)
            // Back to screen coordinates (bottom-left origin).
            let screenOrigin = CGPoint(x: contentFrame.minX + origin.x, y: contentFrame.maxY - origin.y - size.height)
            panel.setFrame(CGRect(origin: screenOrigin, size: size), display: true)
        }
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        ringWindow.orderFront(nil)
        panel.orderFront(nil)
    }

    /// While a step shows, the ring follows the control as the window
    /// scrolls or resizes. Stops with the coach.
    private func follow() {
        followTimer?.invalidate()
        followTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let current = self.step else { return }
                let view = AOMCoachRegistry.shared.visibleView(current.spot.id)
                guard let window = view?.window ?? self.host, window.isVisible else { self.end(); return }
                self.place(current.spot, view: view)
            }
        }
        followTimer?.tolerance = 0.1
    }

    private func installKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return event }
                let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                switch event.keyCode {
                case 53: self.end(); return nil                              // Esc
                case 124 where command: self.next(); return nil              // ⌘→
                case 123 where command: self.back(); return nil              // ⌘←
                default: return event
                }
            }
        }
    }

    private func makeRingWindow() -> NSWindow {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenAuxiliary, .transient]
        window.contentView = NSHostingView(rootView: AOMCoachRing(controller: self))
        ringWindow = window
        return window
    }

    private func makeNotePanel() -> NSPanel {
        let panel = AOMCoachNotePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        let hosting = NSHostingView(rootView: AOMCoachNote(controller: self))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        notePanel = panel
        return panel
    }
}

/// The note takes clicks without taking the keyboard from the page.
private final class AOMCoachNotePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The ring: 3 pt, 6 pt outside the control; faded when it is disabled.
struct AOMCoachRing: View {
    @ObservedObject var controller: AOMCoachController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { _ in
            if let step = controller.step, let ring = step.ring {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .strokeBorder(AOMColor.accent.opacity(step.available ? 1 : 0.4),
                                  style: StrokeStyle(lineWidth: AOMCoachLayout.ringWidth, dash: step.available ? [] : [6, 4]))
                    .frame(width: ring.width, height: ring.height)
                    .offset(x: ring.minX, y: ring.minY)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: controller.step?.ring)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The note beside the ring: what it is, its shortcut, and the way on.
struct AOMCoachNote: View {
    @ObservedObject var controller: AOMCoachController

    var body: some View {
        if let step = controller.step {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "scope").foregroundStyle(AOMColor.accent).accessibilityHidden(true)
                    Text(step.count > 1 ? "\(step.courseTitle ?? "Show Me Where") · \(step.index + 1) of \(step.count)" : "Show Me Where")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                    Spacer(minLength: AOMSpace.x2)
                    Button { controller.end() } label: {
                        Image(systemName: "xmark").font(AOMFont.callout)
                            .frame(width: AOMIcon.row, height: AOMIcon.row).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("End (Esc)").accessibilityLabel("End coach")
                }
                Text(step.spot.title).aomText(AOMFont.headline, AOMColor.text)
                Text(step.spot.detail).aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let shortcut = step.spot.shortcut {
                    Text(shortcut).aomText(AOMFont.mono, AOMColor.text)
                        .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                        .accessibilityLabel("Shortcut \(shortcut)")
                }
                if step.ring == nil {
                    Label("Not on screen in \(step.spot.place) right now.", systemImage: "eye.slash")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                } else if !step.available {
                    Label("Unavailable right now", systemImage: "nosign")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                HStack(spacing: AOMSpace.x2) {
                    Text(step.count > 1 ? "⌘← ⌘→ · Esc" : "Esc to close").aomText(AOMFont.caption, AOMColor.textGuide)
                    Spacer(minLength: AOMSpace.x2)
                    if step.ring == nil {
                        Button("Try Again") { controller.retry() }
                    }
                    if step.index > 0 { Button("Back") { controller.back() } }
                    Button(step.index + 1 < step.count ? "Next" : "Done") { controller.next() }
                        .aomPrimaryButton()
                }
                .aomButtonDefaults()
            }
            .padding(AOMSpace.x4)
            .frame(width: 300)
            .aomFloatingSurface(.panel, radius: AOMRadius.panel)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(AOMCoachLayout.announcement(step: step.index + 1, of: step.count,
                                                             title: step.spot.title, available: step.available))
        }
    }
}
