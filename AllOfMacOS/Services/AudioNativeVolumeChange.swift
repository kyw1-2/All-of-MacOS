import CoreFoundation
import Foundation

/// A hardware mute can conceal a high stored scalar. An intentional increase
/// may unmute only after the requested scalar is verified on the same output.
/// HAL write acceptance alone is not evidence of either change.
enum AudioNativeVolumeChange {
    enum Mute: Equatable { case unavailable, muted, partial, unmuted }

    enum Outcome: Equatable {
        case applied(Float), routeChanged, unreadable, refused, notConfirmed

        var issue: String {
            switch self {
            case .applied: ""
            case .routeChanged: "Output changed during volume adjustment"
            case .unreadable: "Cannot read the selected output"
            case .refused: "Output refused volume change"
            case .notConfirmed: "Could not confirm volume and mute on the selected output"
            }
        }
    }

    struct IO {
        let isCurrent: () -> Bool
        let level: () -> Float?
        let mute: () -> Mute?
        let writeLevel: (Float) -> Bool
        let writeMute: (Bool) -> Bool
    }

    private static let tolerance: Float = 0.001

    static func apply(initial: Float, requested: Float, io: IO, attempts: Int,
                      wait: @escaping (@escaping () -> Void) -> Void,
                      completion: @escaping (Outcome) -> Void) {
        guard initial.isFinite, requested.isFinite, (0...1).contains(initial),
              (0...1).contains(requested) else { completion(.unreadable); return }
        guard io.isCurrent() else { completion(.routeChanged); return }
        guard requested != initial else { completion(.applied(initial)); return }
        let needsUnmute: Bool
        if requested > initial {
            guard let previous = io.mute() else { completion(.unreadable); return }
            needsUnmute = previous == .muted
        } else {
            needsUnmute = false
        }
        guard io.isCurrent() else { completion(.routeChanged); return }
        guard io.writeLevel(requested) else { completion(.refused); return }

        func scalarMatches(_ level: Float?) -> Bool {
            guard let level, level.isFinite, abs(level - requested) < tolerance else { return false }
            return !needsUnmute || level > initial
        }
        func finishUnconfirmed() {
            // A driver can reject a channel write or reset the scalar as it
            // unmutes. Best effort restore ONLY the original device's mute.
            guard io.isCurrent() else { completion(.routeChanged); return }
            _ = io.writeMute(true)
            completion(.notConfirmed)
        }
        func verifyUnmuted(_ remaining: Int, wroteMute: Bool) {
            guard io.isCurrent() else { completion(.routeChanged); return }
            let state = io.mute()
            let level = io.level()
            guard io.isCurrent() else { completion(.routeChanged); return }
            if let level, scalarMatches(level), state == .unmuted {
                completion(.applied(level))
            } else if level.map({ $0 > requested + tolerance }) == true || remaining == 0 {
                if wroteMute { finishUnconfirmed() } else { completion(.notConfirmed) }
            } else {
                wait { verifyUnmuted(remaining - 1, wroteMute: wroteMute) }
            }
        }
        func verifyScalar(_ remaining: Int) {
            guard io.isCurrent() else { completion(.routeChanged); return }
            let level = io.level()
            guard io.isCurrent() else { completion(.routeChanged); return }
            guard let level, scalarMatches(level) else {
                if remaining > 0 { wait { verifyScalar(remaining - 1) } }
                else { completion(.notConfirmed) }
                return
            }
            guard needsUnmute else { completion(.applied(level)); return }
            let state = io.mute()
            guard io.isCurrent() else { completion(.routeChanged); return }
            if state == .unmuted {
                // The driver or user already cleared mute; never write it again.
                verifyUnmuted(remaining, wroteMute: false)
                return
            }
            // Even a confirmed scalar may have moved again while the mute
            // property was queried. Don't alter a partly changed channel set.
            guard state == .muted, scalarMatches(io.level()) else { completion(.notConfirmed); return }
            guard io.isCurrent() else { completion(.routeChanged); return }
            guard io.writeMute(false) else { finishUnconfirmed(); return }
            verifyUnmuted(remaining, wroteMute: true)
        }
        verifyScalar(max(0, attempts))
    }

    enum Fallback: Double { case output = 0.5, input = 0.8 }

    /// The established defaults apply only to an explicit unmute with no
    /// history. Never treat malformed history as intent to raise the level.
    static func unmutePercent(_ saved: Any?, fallback: Fallback) -> Double? {
        guard let saved else { return fallback.rawValue * 100 }
        guard let number = saved as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value > 0, value <= 1 else { return nil }
        return value * 100
    }
}
