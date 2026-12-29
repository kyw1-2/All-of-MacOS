import CoreGraphics
import Foundation
import os

/// One key event of another app, as the tap saw it.
public struct KeyTapKey: Sendable {
    public enum Kind: Sendable { case down, up, modifiers }
    /// Where the key is by the time main hears of it.
    public enum Standing: Sendable {
        /// Held back: main says who gets it.
        case asked
        /// It went on to its app. Main may look at it and never act on it.
        case told
        /// AOM's: no app got it.
        case taken
    }
    public var kind: Kind
    public var standing = Standing.asked
    /// For a taken key, the app in front when it was judged.
    public var app: String?
    public var keyCode: UInt16
    public var flags: CGEventFlags
    public var isRepeat: Bool
    /// What it types; read only while something looks at typing.
    public var text: String?
    /// System uptime when it was pressed, which is not when main hears of it.
    public var time: TimeInterval

    public init(kind: Kind, keyCode: UInt16, flags: CGEventFlags = [], isRepeat: Bool = false, text: String? = nil,
                time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.kind = kind; self.keyCode = keyCode; self.flags = flags
        self.isRepeat = isRepeat; self.text = text; self.time = time
    }
}

/// A key with the modifiers that count, as a trigger names it.
public struct KeyTapChord: Hashable, Sendable {
    public var keyCode: UInt16
    /// ⌘, ⌥, ⌃, ⇧ and fn, in the bits events and AppKit share.
    public var modifiers: UInt64

    /// F1 to F20: macOS marks them with fn whether or not fn is held.
    private static let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                                    105, 107, 113, 106, 64, 79, 80, 90]
    private static let counted: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]

    public init(keyCode: UInt16, modifiers: UInt64) {
        var flags = CGEventFlags(rawValue: modifiers).intersection(Self.counted)
        if Self.functionKeys.contains(keyCode) { flags.remove(.maskSecondaryFn) }
        self.keyCode = keyCode
        self.modifiers = flags.rawValue
    }

    public init(_ key: KeyTapKey) { self.init(keyCode: key.keyCode, modifiers: key.flags.rawValue) }
}

/// Whose a bound chord is, said on the tap's thread.
public enum KeyTapVerdict: Equatable, Sendable {
    /// AOM's, with the app in front it was judged for.
    case mine(app: String?)
    /// The app's: AOM is paused, or the chord belongs to another app's binding.
    case theirs
    /// Only the main thread can say.
    case ask
}

/// 9.1 (survey 04-1): which keys AOM has to see before they go on, told apart
/// without the main thread.
///
/// Typing goes on at once, and since 9.2 so does a chord nothing is bound to
/// (⌘A, ⌃→): only bound ones are judged, on the tap's own thread. Main is
/// asked about the last letter of an abbreviation and about every key while
/// something on screen takes them.
public struct KeyTapPlan: Equatable, Sendable {
    public enum Route: Equatable, Sendable {
        /// Nothing in AOM looks at it.
        case pass
        /// It goes on, and AOM hears of it in order.
        case tell
        /// Something is bound to it, or it is Esc.
        case judge
        /// It may be AOM's: the main thread says.
        case ask
    }

    /// Every key and chord something in AOM is bound to, in any app.
    public var bound: Set<KeyTapChord>
    /// A key sequence is watched: every press and release is told.
    public var followsSequences: Bool
    /// The last letters, in lower case, of the abbreviations that expand.
    public var abbreviationEnds: Set<Character>

    public init(bound: Set<KeyTapChord> = [], followsSequences: Bool = false, abbreviationEnds: Set<Character> = []) {
        self.bound = bound
        self.followsSequences = followsSequences
        self.abbreviationEnds = abbreviationEnds
    }

    public static let escape: UInt16 = 53
    private static let chord: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
    /// ⌘C and ⌘X: the clipboard history looks at the pasteboard right after.
    private static let copies: Set<UInt16> = [8, 7]

    public func route(_ key: KeyTapKey, followsTyping: Bool = false, takesEveryKey: Bool = false) -> Route {
        guard key.kind == .down else { return followsSequences ? .tell : .pass }
        if takesEveryKey { return .ask }
        // The repeat of a press that went on goes on too.
        if !key.isRepeat, key.keyCode == Self.escape || bound.contains(KeyTapChord(key)) { return .judge }
        return unbound(key, followsTyping: followsTyping)
    }

    /// The way of a key that no binding wants.
    public func unbound(_ key: KeyTapKey, followsTyping: Bool = false) -> Route {
        let isChord = !key.flags.isDisjoint(with: Self.chord)
        if !isChord, let last = key.text?.lowercased().last, abbreviationEnds.contains(last) { return .ask }
        let copies = Self.copies.contains(key.keyCode) && key.flags.intersection(Self.chord) == .maskCommand
        return followsSequences || followsTyping || !abbreviationEnds.isEmpty || copies ? .tell : .pass
    }
}

/// The plan with what the tap has to remember: the keys whose press AOM took.
struct KeyTapFilter {
    enum Step: Equatable {
        case pass, tell, judge, ask
        /// The rest of a press AOM took: main hears of it, no app does.
        case keep
    }

    let plan: KeyTapPlan
    private(set) var taken = Set<UInt16>()

    init(plan: KeyTapPlan) { self.plan = plan }

    mutating func step(_ key: KeyTapKey, followsTyping: Bool = false, takesEveryKey: Bool = false) -> Step {
        if key.kind != .modifiers, taken.contains(key.keyCode) {
            if key.kind == .up { taken.remove(key.keyCode); return .keep }
            if key.isRepeat { return .keep }
            // Down again without an up: that release never got here (secure
            // input, a disabled tap). Main still holds the old press.
            taken.remove(key.keyCode)
            return .ask
        }
        switch plan.route(key, followsTyping: followsTyping, takesEveryKey: takesEveryKey) {
        case .pass: return .pass
        case .tell: return .tell
        case .judge: return .judge
        case .ask: return .ask
        }
    }

    mutating func answered(_ key: KeyTapKey, mine: Bool) {
        if mine, key.kind == .down { taken.insert(key.keyCode) }
    }

    /// Presses the tap before this one took that hadn't ended with it.
    mutating func adopt(_ keys: Set<UInt16>) { taken.formUnion(keys) }
}

/// A question to the main thread that a key waits for. It ends one of two
/// ways: main hadn't begun in time, so the key goes on and main never acts on
/// it; or main had, so the key is main's and goes nowhere else (9.2). Until
/// then a key main was slow over went on after 1.2 s while main acted on it.
final class KeyTapQuestion: @unchecked Sendable {
    private enum State { case waiting, begun, dropped }
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var state = State.waiting
    private var mine = false

    /// On main: whether to answer at all.
    func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard state == .waiting else { return false }
        state = .begun
        return true
    }

    func finish(_ mine: Bool) {
        lock.lock(); self.mine = mine; lock.unlock()
        done.signal()
    }

    /// On the tap's thread: whether AOM takes the key.
    func wait(_ patience: TimeInterval) -> Bool {
        if done.wait(timeout: .now() + patience) == .timedOut {
            lock.lock()
            let begun = state == .begun
            if !begun { state = .dropped }
            lock.unlock()
            guard begun else { return false }
            // Being answered this moment. A key that isn't AOM's is told apart
            // in microseconds, so an answer that takes this long is an action.
            if done.wait(timeout: .now() + patience) == .timedOut { return true }
        }
        lock.lock(); defer { lock.unlock() }
        return mine
    }
}

/// The keys of every app, on a thread of their own. macOS holds each key back
/// until the tap answers; on the main thread, typing anywhere waited for
/// whatever AOM was doing there.
public final class KeyTap: @unchecked Sendable {
    /// Something on screen that takes keys typed in other apps while it shows.
    public enum Taker: Hashable, Sendable {
        /// These answer to every key.
        case missionControl, windowSwitcher
        /// These close with Esc.
        case selection, clipboardPanel, captureShelf
    }
    private static let takers = OSAllocatedUnfairLock<Set<Taker>>(initialState: [])

    public static func set(_ taker: Taker, takesKeys: Bool) {
        takers.withLock { if takesKeys { $0.insert(taker) } else { $0.remove(taker) } }
    }

    /// Something shows that Esc closes. Any thread.
    public static var escapeCloses: Bool { takers.withLock { !$0.isDisjoint(with: [.selection, .clipboardPanel, .captureShelf]) } }
    private static var everyKeyIsTaken: Bool {
        takers.withLock { $0.contains(.missionControl) || $0.contains(.windowSwitcher) }
    }

    /// How long a key that may be AOM's waits for a busy main thread.
    static let patience: TimeInterval = 0.6

    private let ignoredTag: Int64
    private let followsTyping: () -> Bool
    private let judge: (KeyTapKey) -> KeyTapVerdict
    private let answer: (KeyTapKey) -> Bool
    private let lost: () -> Void
    /// The tap's thread only.
    private var filter: KeyTapFilter
    /// 9.3.1: what a tap still held when it ended. A shortcut that changes the
    /// bindings ends its own tap, and so does the ⌘V that empties the paste
    /// stack: the rest of that press, its repeats and its release, went to the
    /// app. The tap's thread only.
    private static var heldOver = Set<UInt16>()
    /// Set once, while the tap is made.
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// nil when macOS refuses the tap (no Accessibility or Input Monitoring).
    /// `judge` runs on the tap's thread and may read only what is behind a lock.
    /// `answer` and `lost` run on the main thread: whether AOM takes a key it
    /// is asked about, and that the tap was off for a while.
    public init?(plan: KeyTapPlan, ignoring tag: Int64, followsTyping: @escaping () -> Bool,
                 judge: @escaping (KeyTapKey) -> KeyTapVerdict,
                 answer: @escaping (KeyTapKey) -> Bool, lost: @escaping () -> Void) {
        filter = KeyTapFilter(plan: plan)
        ignoredTag = tag
        self.followsTyping = followsTyping
        self.judge = judge
        self.answer = answer
        self.lost = lost
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let (port, source) = AOMInputThread.makeTap(at: .cgSessionEventTap, mask: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<KeyTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.port = port
        self.source = source
        AOMInputThread.shared.startTap(port, source: source)
    }

    /// Ends the tap; its owner calls it before letting go. A key may be on its
    /// way through, so the tap stays until its thread is past it.
    public func invalidate() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            withExtendedLifetime(self) {
                Self.heldOver.formUnion(filter.taken)
                CFMachPortInvalidate(port)
                AOMInputThread.shared.remove(source)
            }
        }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type.disablesEventTap {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            onMain(lost)
            return .passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != ignoredTag else { return .passUnretained(event) }
        if !Self.heldOver.isEmpty {
            filter.adopt(Self.heldOver)
            Self.heldOver = []
        }
        let typing = followsTyping()
        let key = Self.key(type, event, withText: typing || !filter.plan.abbreviationEnds.isEmpty)
        let mine: Bool
        switch filter.step(key, followsTyping: typing, takesEveryKey: Self.everyKeyIsTaken) {
        case .pass: mine = false
        case .tell: mine = false; tell(key, .told)
        case .keep: mine = true; tell(key, .taken)
        case .ask: mine = ask(key)
        case .judge:
            switch judge(key) {
            case .mine(let app):
                mine = true
                filter.answered(key, mine: true)
                tell(key, .taken, app: app)
            case .ask: mine = ask(key)
            case .theirs:
                switch filter.plan.unbound(key, followsTyping: typing) {
                case .tell: mine = false; tell(key, .told)
                case .ask: mine = ask(key)
                case .pass, .judge: mine = false
                }
            }
        }
        return mine ? nil : .passUnretained(event)
    }

    private func tell(_ key: KeyTapKey, _ standing: KeyTapKey.Standing, app: String? = nil) {
        var key = key
        key.standing = standing
        key.app = app
        onMain { [answer] in _ = answer(key) }
    }

    /// Holds the key until main answers, 0.6 s at most.
    private func ask(_ key: KeyTapKey) -> Bool {
        let question = KeyTapQuestion()
        onMain { [answer] in if question.begin() { question.finish(answer(key)) } }
        let mine = question.wait(Self.patience)
        filter.answered(key, mine: mine)
        return mine
    }

    private static func key(_ type: CGEventType, _ event: CGEvent, withText: Bool) -> KeyTapKey {
        let kind: KeyTapKey.Kind = type == .keyDown ? .down : type == .keyUp ? .up : .modifiers
        var key = KeyTapKey(kind: kind, keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags,
                            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        if withText, kind == .down {
            var characters = [UniChar](repeating: 0, count: 8)
            var length = 0
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &characters)
            if length > 0 { key.text = String(decoding: characters.prefix(length), as: UTF16.self) }
        }
        return key
    }

    /// In order, and in the common modes rather than through the main queue,
    /// which stands still under an alert that a queued block opened.
    private func onMain(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}

extension CGEventType {
    public var disablesEventTap: Bool { self == .tapDisabledByTimeout || self == .tapDisabledByUserInput }
}

/// The thread and run loop of the taps every app's input goes through, running
/// from the first of them on: a busy main thread doesn't hold them up. What
/// runs here runs between two keys, so it is short and reads what is its own
/// or behind a lock.
public final class AOMInputThread {
    public static let shared = AOMInputThread()
    public let runLoop: CFRunLoop

    // Don't start the thread if creation fails, or publish the source before
    // its owner has stored both handles for callbacks.
    public static func makeTap(at location: CGEventTapLocation, mask: CGEventMask,
                               callback: @escaping CGEventTapCallBack, userInfo: UnsafeMutableRawPointer)
        -> (CFMachPort, CFRunLoopSource)? {
        guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback, userInfo: userInfo) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        return (port, source)
    }

    public func startTap(_ port: CFMachPort, source: CFRunLoopSource) {
        add(source)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    public func add(_ source: CFRunLoopSource) {
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CFRunLoopWakeUp(runLoop)
    }

    public func remove(_ source: CFRunLoopSource) { CFRunLoopRemoveSource(runLoop, source, .commonModes) }

    /// In the order asked.
    public func perform(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { autoreleasepool(invoking: work) }
        CFRunLoopWakeUp(runLoop)
    }

    private init() {
        final class Box: @unchecked Sendable { var loop: CFRunLoop? }
        let box = Box()
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            let loop = CFRunLoopGetCurrent()
            box.loop = loop
            // A loop with nothing to wait for returns: this source never fires.
            var context = CFRunLoopSourceContext()
            CFRunLoopAddSource(loop, CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context), .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.kyw.allofmacos.input"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = box.loop!
    }
}
