import Foundation

// 9.4 (D3): the hardware helper's part of "Stay awake with the lid closed". The
// helper build passes -D AOM_HELPER; the app compiles it only in debug builds,
// for its tests.
#if AOM_HELPER || AOM_HELPER_TESTS

/// macOS sleeps when the lid closes unless its own switch for that is off
/// ("disablesleep" of pmset). This turns it off for as long as someone keeps
/// asking, and on again whatever happens: a file says it was AOM that turned it
/// off, so a helper that starts after a crash or a restart puts it right.
/// Used on one queue only.
public final class LidHold {
    public static let lease: TimeInterval = 45

    private let marker: URL
    private let read: () -> Bool?
    private let write: (Bool) -> Bool
    private let isClosed: () -> Bool
    private let sleep: () -> Void
    private let isHot: () -> Bool
    private var deadline: TimeInterval?

    /// - read: whether macOS's sleep is off now; nil when it doesn't say.
    /// - write: turns it off or on, and says whether it is so afterwards.
    /// - isClosed: the lid is closed and nothing but this keeps the Mac awake.
    public init(marker: URL, read: @escaping () -> Bool?, write: @escaping (Bool) -> Bool, isClosed: @escaping () -> Bool,
                sleep: @escaping () -> Void, isHot: @escaping () -> Bool) {
        (self.marker, self.read, self.write, self.isClosed, self.sleep, self.isHot) = (marker, read, write, isClosed, sleep, isHot)
    }

    public var isHeld: Bool { deadline != nil }
    /// Something is left to put right.
    public var isOwed: Bool { FileManager.default.fileExists(atPath: marker.path) }

    /// Begins, or goes on. The reason it can't, or nil.
    public func hold(now: TimeInterval) -> String? {
        if isHot() {
            _ = release()
            return "The Mac is too warm to stay awake with the lid closed"
        }
        if deadline == nil {
            guard let isOff = read() else { return "macOS doesn’t say whether it sleeps with the lid closed" }
            // Off already, and not by AOM: then it isn't AOM's to turn on again.
            guard !isOff || isOwed else { return "Another app already keeps the Mac awake with the lid closed" }
            // Written first: a crash between the two leaves nothing behind.
            guard FileManager.default.createFile(atPath: marker.path, contents: Data("1".utf8), attributes: [.posixPermissions: 0o600]) else {
                return "The helper couldn’t note what to put back"
            }
            guard write(true) else {
                _ = release()
                return "macOS didn’t take the setting"
            }
        }
        deadline = now + Self.lease
        return nil
    }

    /// Puts it back, and lets a closed Mac go to sleep: it had missed its cue.
    /// False when macOS doesn't take it; then it is still owed.
    @discardableResult
    public func release() -> Bool {
        deadline = nil
        guard isOwed else { return true }
        guard write(false) else { return false }
        try? FileManager.default.removeItem(at: marker)
        if isClosed() { sleep() }
        return true
    }

    /// Every few seconds: nobody asked again in time, or it got hot.
    public func look(now: TimeInterval) {
        if let deadline, now >= deadline || isHot() { release() } else if deadline == nil, isOwed { release() }
    }
}

#endif
