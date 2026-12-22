import AOMCore
import CoreGraphics
import Foundation

/// Looks whether Mission Control shows, off the main thread (9.2): one look at
/// a time, and each sets when the next one is due. The main thread hears of it
/// only when Mission Control opened, while it shows and when it closed. Until
/// 9.1 a timer woke that thread twice a second, all day, mostly to find
/// nothing.
final class MissionControlWatch: @unchecked Sendable {
    /// What a look found: the thumbnails, or nil while Mission Control is closed.
    typealias Finding = [MissionControlThumbnail]

    /// The Dock says when Mission Control is about to show; for this long the
    /// looks are quick, so the ✕ buttons arrive with the animation.
    static let burst: TimeInterval = 4

    private let queue: DispatchQueue
    private let mayLook: () -> Bool
    private let look: () -> Finding?
    /// Called on `queue`, with the number `start` was given.
    private let tell: (Int, Finding?) -> Void
    private let secondsSinceInput: () -> TimeInterval
    private let defaults: UserDefaults

    // On `queue` only.
    private var timer: DispatchSourceTimer?
    private var run: Int?
    private var isShowing = false
    private var quickUntil: TimeInterval = 0

    init(queue: DispatchQueue = DispatchQueue(label: "com.kyw.allofmacos.mission-control-probe", qos: .utility),
         defaults: UserDefaults = TriggerSuppression.defaultsForCurrentProcess(tag: "MissionControl"),
         mayLook: @escaping () -> Bool, look: @escaping () -> Finding?, tell: @escaping (Int, Finding?) -> Void,
         secondsSinceInput: @escaping () -> TimeInterval = {
             CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
         }) {
        self.queue = queue
        self.defaults = defaults
        self.mayLook = mayLook
        self.look = look
        self.tell = tell
        self.secondsSinceInput = secondsSinceInput
    }

    deinit { timer?.cancel() }

    /// Pure: how long until the next look. Mission Control opens only when
    /// someone does something, and the Dock announces it; the looks between
    /// are a backstop for a Mac where it doesn't.
    static func pause(showing: Bool, quick: Bool, announced: Bool, sinceInput: TimeInterval) -> TimeInterval {
        if quick { return 0.2 }
        if showing { return 0.5 }
        if announced { return 2 }
        return sinceInput < 1.5 ? 0.5 : 3
    }

    // MARK: From any thread

    /// `run` comes back with every finding, so one of an ended run is told apart.
    func start(run: Int) {
        queue.async {
            self.run = run
            self.isShowing = false
            self.quickUntil = 0
            self.next(in: 0)
        }
    }

    func stop() {
        queue.async {
            self.run = nil
            self.timer?.cancel()
            self.timer = nil
        }
    }

    /// Mission Control is about to show.
    func expectOpening() {
        queue.async {
            guard self.run != nil else { return }
            self.quickUntil = ProcessInfo.processInfo.systemUptime + Self.burst
            self.next(in: 0)
        }
    }

    // MARK: On the queue

    /// Whether the last opening came with the Dock's word. Kept across
    /// launches, and assumed until one comes without it.
    static let announcedKey = "AOMMissionControlAnnounced"
    private var isAnnounced: Bool {
        get { defaults.object(forKey: Self.announcedKey) as? Bool ?? true }
        set { if newValue != isAnnounced { defaults.set(newValue, forKey: Self.announcedKey) } }
    }

    private func next(in delay: TimeInterval) {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // A third of the pause as slack lets the look share a wake-up.
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(Int(delay * 330)))
        timer.setEventHandler { [weak self] in self?.lookNow() }
        self.timer = timer
        timer.activate()
    }

    private func lookNow() {
        guard let run else { return }
        let isQuick = ProcessInfo.processInfo.systemUptime < quickUntil
        let finding = mayLook() ? look() : nil
        if let finding {
            if !isShowing { isAnnounced = isQuick }
            isShowing = true
            tell(run, finding)
        } else if isShowing {
            isShowing = false
            tell(run, nil)
        }
        next(in: Self.pause(showing: isShowing, quick: isQuick, announced: isAnnounced, sinceInput: secondsSinceInput()))
    }
}
