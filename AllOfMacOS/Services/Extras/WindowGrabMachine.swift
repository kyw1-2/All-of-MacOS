import CoreGraphics
import Foundation

/// 9.4 (A2): what becomes of a press with the grab keys held, without windows
/// or events: whether an app gets it, and when the window follows.
///
/// The press is kept back until it is known what it is. Moved a little, it
/// carries the window; let go in place, or over something that can't be
/// carried, the app gets the click as if AOM weren't there.
struct WindowGrabMachine: Equatable {
    enum Button: Equatable { case left, right }
    enum Verb: Equatable { case move, resize }

    enum Effect: Equatable {
        /// Find the window under the press, away from this thread.
        case look(CGPoint)
        case begin(Verb, from: CGPoint)
        case follow(CGPoint)
        case drop(CGPoint)
        case cancel
        /// The app gets the press it hasn't seen, and what follows directly.
        case giveBackPress(Button, CGPoint)
        /// Press and release both.
        case giveBackClick(Button, CGPoint)
    }

    static let slack: CGFloat = 4

    private enum State: Equatable {
        case idle
        /// `found`: nil until the window has answered.
        case pressed(Button, Verb, CGPoint, found: Bool?, latest: CGPoint)
        case carrying(Button)
        /// The press was given back; the rest of it goes on.
        case passing(Button)
    }

    private var state = State.idle
    var isIdle: Bool { state == .idle }
    var isCarrying: Bool { if case .carrying = state { true } else { false } }

    /// ⇧ with the left button resizes, for a trackpad.
    static func verb(_ button: Button, shift: Bool, resizes: Bool) -> Verb? {
        switch button {
        case .left: shift && resizes ? .resize : .move
        case .right: resizes ? .resize : nil
        }
    }

    /// Whether the app gets the event, and what else happens.
    mutating func pressed(_ button: Button, at point: CGPoint, verb: Verb) -> (passes: Bool, effects: [Effect]) {
        // A second button while one is held: neither carries anything.
        guard state == .idle else { return (true, []) }
        state = .pressed(button, verb, point, found: nil, latest: point)
        return (false, [.look(point)])
    }

    /// The window under the press can be carried, or not.
    mutating func looked(found: Bool) -> [Effect] {
        guard case .pressed(let button, let verb, let start, nil, let latest) = state else { return [] }
        guard found else {
            state = .passing(button)
            return [.giveBackPress(button, start)]
        }
        state = .pressed(button, verb, start, found: true, latest: latest)
        return begun(button, verb, start, latest)
    }

    mutating func dragged(_ button: Button, to point: CGPoint) -> (passes: Bool, effects: [Effect]) {
        switch state {
        case .idle: return (true, [])
        case .passing: return (true, [])
        case .carrying(let held):
            guard held == button else { return (true, []) }
            return (false, [.follow(point)])
        case .pressed(let held, let verb, let start, let found, _):
            guard held == button else { return (true, []) }
            state = .pressed(held, verb, start, found: found, latest: point)
            return (false, found == true ? begun(held, verb, start, point) : [])
        }
    }

    mutating func released(_ button: Button, at point: CGPoint) -> (passes: Bool, effects: [Effect]) {
        switch state {
        case .idle: return (true, [])
        case .passing(let held):
            if held == button { state = .idle }
            return (true, [])
        case .carrying(let held):
            guard held == button else { return (true, []) }
            state = .idle
            return (false, [.drop(point)])
        case .pressed(let held, _, let start, _, _):
            guard held == button else { return (true, []) }
            state = .idle
            return (false, [.giveBackClick(held, start)])
        }
    }

    /// The tap was off, or AOM was paused: whatever was held isn't any more.
    @discardableResult mutating func lost() -> Effect { state = .idle; return .cancel }

    private mutating func begun(_ button: Button, _ verb: Verb, _ start: CGPoint, _ now: CGPoint) -> [Effect] {
        guard hypot(now.x - start.x, now.y - start.y) > Self.slack else { return [] }
        state = .carrying(button)
        return [.begin(verb, from: start), .follow(now)]
    }
}
