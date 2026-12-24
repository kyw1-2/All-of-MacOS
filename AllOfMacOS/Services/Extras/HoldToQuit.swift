import AOMCore
import AppKit

/// 9.4 (A8): ⌘Q in the apps that are chosen quits only when it is meant. The
/// key is held for a moment, or pressed twice; a quick press does nothing and
/// says what to do instead. (Supercharge has it per app; Chrome has its own.)
@MainActor
final class HoldToQuit: AOMExtraService {
    enum Way: String, CaseIterable {
        case hold, twice
        var title: String { self == .hold ? "Hold" : "Press Twice" }
    }

    static let wayKey = "AOMHoldToQuit.way"
    static let secondsKey = "AOMHoldToQuit.seconds"
    static let closesKey = "AOMHoldToQuit.closesToo"
    static let apps = AOMAppList(key: "AOMHoldToQuit.apps")
    static let usualSeconds = 0.6
    static let seconds: ClosedRange<Double> = 0.4...1.5

    struct Options: Equatable {
        var way = Way.hold
        var seconds = HoldToQuit.usualSeconds

        static func read(_ defaults: UserDefaults = .standard) -> Options {
            let seconds = defaults.object(forKey: HoldToQuit.secondsKey) as? Double ?? HoldToQuit.usualSeconds
            return Options(way: defaults.string(forKey: HoldToQuit.wayKey).flatMap(Way.init(rawValue:)) ?? .hold,
                           seconds: min(max(seconds, HoldToQuit.seconds.lowerBound), HoldToQuit.seconds.upperBound))
        }
    }

    /// What a press and its release come to, without a clock of its own.
    struct Machine: Equatable {
        enum Step: Equatable {
            case nothing
            /// Look again at this time: it may have been held long enough by then.
            case wait(until: TimeInterval)
            /// The app gets the key.
            case send
            /// It was too short: say how it works.
            case explain
        }

        private struct Press: Equatable {
            var key: UInt16
            var pid: pid_t
            var due: TimeInterval
        }

        var options = Options()
        private var held: Press?
        private var first: Press?

        init(options: Options = Options()) { self.options = options }

        mutating func pressed(_ key: UInt16, pid: pid_t, at time: TimeInterval) -> Step {
            switch options.way {
            case .hold:
                let due = time + options.seconds
                held = Press(key: key, pid: pid, due: due)
                return .wait(until: due)
            case .twice:
                if let first, first.key == key, first.pid == pid, time <= first.due {
                    self.first = nil
                    return .send
                }
                first = Press(key: key, pid: pid, due: time + options.seconds)
                return .explain
            }
        }

        mutating func released(_ key: UInt16, at time: TimeInterval) -> Step {
            guard let held, held.key == key else { return .nothing }
            self.held = nil
            return .explain
        }

        /// The time asked for by `.wait` has come.
        mutating func looked(at time: TimeInterval) -> Step {
            guard let held, time >= held.due - 0.005 else { return .nothing }
            self.held = nil
            return .send
        }

        mutating func letGo() {
            held = nil
            first = nil
        }
    }

    private static let claim = "holdToQuit"
    private var machine = Machine()
    private var timer: Timer?
    /// The app and key the running press is about.
    private var target: (pid: pid_t, name: String, key: UInt16)?
    /// When ⌘⇥ was last pressed. Until ⌘ is let go the switcher is up, and Q
    /// there is about the app it stands on.
    private let switcher = AOMLocked<TimeInterval?>(nil)

    func start() { settingsChanged() }

    func settingsChanged() {
        cancel()
        machine = Machine(options: .read())
        let quit = AOMLetterKeys.codeOrUsual("q")
        let guarded: Set<UInt16> = UserDefaults.standard.bool(forKey: Self.closesKey) ? [quit, AOMLetterKeys.codeOrUsual("w")] : [quit]
        let command = CGEventFlags.maskCommand
        let chords = guarded.map { KeyTapChord(keyCode: $0, modifiers: command.rawValue) }
        let tabs = [command, command.union(.maskShift)].map { KeyTapChord(keyCode: 48, modifiers: $0.rawValue) }
        AOMFrontAppKeys.shared.set(Self.claim, AOMFrontAppKeys.Claim(
            chords: Set(chords + tabs),
            wants: { Self.apps.contains($0.bundleIdentifier) },
            judge: { [switcher] key in
                if key.keyCode == 48 { switcher.value = key.time; return .theirs }
                guard guarded.contains(key.keyCode), !Self.switcherIsUp(since: switcher.value, now: key.time) else { return .theirs }
                return .mine(app: nil)
            },
            answer: { [weak self] in self?.takes($0) ?? false },
            letGo: { [weak self] in self?.cancel() }))
    }

    func stop() {
        AOMFrontAppKeys.shared.set(Self.claim, nil)
        cancel()
    }

    /// ⌘⇥ was pressed, and no modifier has changed since.
    nonisolated static func switcherIsUp(since tab: TimeInterval?, now: TimeInterval,
                                         sinceModifiers: () -> TimeInterval = {
                                             CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged)
                                         }) -> Bool {
        guard let tab, now >= tab else { return false }
        return sinceModifiers() > now - tab
    }

    private func takes(_ key: KeyTapKey) -> Bool {
        // Asked, not taken: something of AOM's has every key just now.
        guard key.standing == .taken, key.keyCode != 48 else { return false }
        switch key.kind {
        case .down:
            guard !key.isRepeat, let app = NSWorkspace.shared.frontmostApplication else { return true }
            target = (app.processIdentifier, app.localizedName ?? "this app", key.keyCode)
            follow(machine.pressed(key.keyCode, pid: app.processIdentifier, at: key.time))
        case .up:
            follow(machine.released(key.keyCode, at: key.time))
        case .modifiers: break
        }
        return true
    }

    private func follow(_ step: Machine.Step) {
        timer?.invalidate()
        timer = nil
        switch step {
        case .nothing: break
        case .wait(let time):
            let timer = Timer(timeInterval: max(0.01, time - ProcessInfo.processInfo.systemUptime), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.follow(self.machine.looked(at: ProcessInfo.processInfo.systemUptime))
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        case .send:
            guard let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return }
            AOMExtraNotice.takeBack()
            AOMFrontAppKeys.send(target.key, .maskCommand, to: target.pid)
            // The key went past the tap that would have told of it.
            if target.key != AOMLetterKeys.codeOrUsual("q") { LastWindowQuit.closed(target.pid) }
        case .explain:
            guard let target else { return }
            let letter = target.key == AOMLetterKeys.codeOrUsual("w") ? "⌘W" : "⌘Q"
            let verb = letter == "⌘W" ? "close" : "quit"
            AOMExtraNotice.say(machine.options.way == .hold ? "Hold \(letter) to \(verb)" : "\(letter) again to \(verb)", target.name,
                               symbol: "hand.raised", key: "holdToQuit")
        }
    }

    private func cancel() {
        timer?.invalidate()
        timer = nil
        machine.letGo()
        target = nil
    }
}
