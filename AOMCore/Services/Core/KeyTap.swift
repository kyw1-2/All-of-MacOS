import CoreGraphics
import Foundation
import os

/// One key event of another app, as the tap saw it.
public struct KeyTapKey: Sendable {
    public enum Kind: Sendable { case down, up, modifiers }
    public var kind: Kind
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

/// 9.1 (survey 04-1): which keys AOM has to see before they go on, told apart
/// without the main thread.
///
/// Typing goes on at once. What can be AOM's is asked: a chord with ⌘, ⌃ or ⌥,
/// an fn chord or a function key, Esc, a key something is bound to on its own,
/// the last letter of an abbreviation, and every key while something on screen
/// takes them.
public struct KeyTapPlan: Equatable, Sendable {
    public enum Route: Equatable, Sendable {
        /// Nothing in AOM looks at it.
        case pass
        /// It goes on, and AOM hears of it in order.
        case tell
        /// It may be AOM's: the main thread says.
        case ask
    }

    /// Keys something is bound to without ⌘, ⌃ or ⌥.
    public var plainKeys: Set<UInt16>
    /// A key sequence is watched: every press and release is told.
    public var followsSequences: Bool
    /// The last letters, in lower case, of the abbreviations that expand.
    public var abbreviationEnds: Set<Character>

    public init(plainKeys: Set<UInt16> = [], followsSequences: Bool = false, abbreviationEnds: Set<Character> = []) {
        self.plainKeys = plainKeys
        self.followsSequences = followsSequences
        self.abbreviationEnds = abbreviationEnds
    }

    private static let escape: UInt16 = 53
    /// F1 to F20.
    private static let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                                    105, 107, 113, 106, 64, 79, 80, 90]
    /// Arrows, Home, End, Page Up, Page Down, Forward Delete and Help carry the
    /// fn flag without fn being held.
    private static let navigationKeys: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121, 117, 114]
    private static let chord: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

    public func route(_ key: KeyTapKey, followsTyping: Bool = false, takesEveryKey: Bool = false) -> Route {
        guard key.kind == .down else { return followsSequences ? .tell : .pass }
        if takesEveryKey || key.keyCode == Self.escape || !key.flags.isDisjoint(with: Self.chord)
            || plainKeys.contains(key.keyCode) || Self.functionKeys.contains(key.keyCode)
            || (key.flags.contains(.maskSecondaryFn) && !Self.navigationKeys.contains(key.keyCode)) { return .ask }
        if let last = key.text?.lowercased().last, abbreviationEnds.contains(last) { return .ask }
        return followsSequences || followsTyping || !abbreviationEnds.isEmpty ? .tell : .pass
    }
}

/// The plan with what the tap has to remember: the keys whose press AOM took.
struct KeyTapFilter {
    enum Step: Equatable {
        case pass, tell, ask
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
        case .ask: return .ask
        }
    }

    mutating func answered(_ key: KeyTapKey, mine: Bool) {
        if mine, key.kind == .down { taken.insert(key.keyCode) }
    }
}

/// A question to the main thread that a key waits for. One that main hasn't
/// begun in time is dropped: the key went on, so nothing may act on it later.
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

    /// On the tap's thread: the answer, or false when none came.
    func wait(_ patience: TimeInterval) -> Bool {
        if done.wait(timeout: .now() + patience) == .timedOut {
            lock.lock()
            let begun = state == .begun
            if !begun { state = .dropped }
            lock.unlock()
            // Being answered this moment: that answer counts.
            guard begun, done.wait(timeout: .now() + patience) == .success else { return false }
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
    public enum Taker: Hashable, Sendable { case missionControl, windowSwitcher }
    private static let takers = OSAllocatedUnfairLock<Set<Taker>>(initialState: [])

    public static func set(_ taker: Taker, takesKeys: Bool) {
        takers.withLock { if takesKeys { $0.insert(taker) } else { $0.remove(taker) } }
    }

    /// How long a key that may be AOM's waits for a busy main thread.
    static let patience: TimeInterval = 0.6

    private let ignoredTag: Int64
    private let followsTyping: () -> Bool
    private let answer: (KeyTapKey) -> Bool
    private let lost: () -> Void
    /// The tap's thread only.
    private var filter: KeyTapFilter
    /// Set once, while the tap is made.
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// nil when macOS refuses the tap (no Accessibility or Input Monitoring).
    /// `answer` and `lost` run on the main thread: whether AOM takes a key, and
    /// that the tap was off for a while.
    public init?(plan: KeyTapPlan, ignoring tag: Int64, followsTyping: @escaping () -> Bool,
                 answer: @escaping (KeyTapKey) -> Bool, lost: @escaping () -> Void) {
        filter = KeyTapFilter(plan: plan)
        ignoredTag = tag
        self.followsTyping = followsTyping
        self.answer = answer
        self.lost = lost
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<KeyTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        self.port = port
        self.source = source
        CFRunLoopAddSource(InputThread.shared.runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        CFRunLoopWakeUp(InputThread.shared.runLoop)
    }

    /// Ends the tap; its owner calls it before letting go. A key may be on its
    /// way through, so the tap stays until its thread is past it.
    public func invalidate() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        let loop = InputThread.shared.runLoop
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            withExtendedLifetime(self) {
                CFMachPortInvalidate(port)
                CFRunLoopRemoveSource(loop, source, .commonModes)
            }
        }
        CFRunLoopWakeUp(loop)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            onMain(lost)
            return .passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != ignoredTag else { return .passUnretained(event) }
        let typing = followsTyping()
        let key = Self.key(type, event, withText: typing || !filter.plan.abbreviationEnds.isEmpty)
        switch filter.step(key, followsTyping: typing, takesEveryKey: Self.takers.withLock { !$0.isEmpty }) {
        case .pass:
            return .passUnretained(event)
        case .tell:
            onMain { [answer] in _ = answer(key) }
            return .passUnretained(event)
        case .keep:
            onMain { [answer] in _ = answer(key) }
            return nil
        case .ask:
            let question = KeyTapQuestion()
            onMain { [answer] in if question.begin() { question.finish(answer(key)) } }
            let mine = question.wait(Self.patience)
            filter.answered(key, mine: mine)
            return mine ? nil : .passUnretained(event)
        }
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

/// The thread and run loop of the key tap, running from the first tap on.
private final class InputThread {
    static let shared = InputThread()
    let runLoop: CFRunLoop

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
