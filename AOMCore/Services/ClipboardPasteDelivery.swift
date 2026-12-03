import Foundation

/// A frontmost PID does not imply keyboard ownership: a nonactivating shelf
/// may still own key focus. Relinquish it before testing readiness or sending.
@MainActor
public enum ClipboardPasteDelivery {
    public struct Environment {
        public var relinquishFocus: () -> Void
        public var targetIsAlive: () -> Bool
        public var targetIsFrontmost: () -> Bool
        public var activateTarget: () -> Bool
        public var clipboardVersion: () -> Int
        public var send: () -> Bool

        public init(relinquishFocus: @escaping () -> Void, targetIsAlive: @escaping () -> Bool,
                    targetIsFrontmost: @escaping () -> Bool, activateTarget: @escaping () -> Bool,
                    clipboardVersion: @escaping () -> Int, send: @escaping () -> Bool) {
            self.relinquishFocus = relinquishFocus; self.targetIsAlive = targetIsAlive
            self.targetIsFrontmost = targetIsFrontmost; self.activateTarget = activateTarget
            self.clipboardVersion = clipboardVersion; self.send = send
        }
    }
    public enum Outcome: Equatable { case pasted, cancelled, clipboardChanged, unavailable, permissionDenied, activationTimedOut }

    /// The loop steps (10 ms each) at which activation is requested again.
    public static let reactivationAttempts: Set<Int> = [15, 40]

    public static func deliver(version: Int, environment e: Environment, attempts: Int = 150,
                        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(10)) }) async -> Outcome {
        guard !Task.isCancelled else { return .cancelled }
        guard e.targetIsAlive() else { return .unavailable }
        guard e.clipboardVersion() == version else { return .clipboardChanged }
        e.relinquishFocus()
        if !e.targetIsFrontmost(), !e.activateTarget() { return .unavailable }
        for index in 0..<max(1, attempts) {
            guard !Task.isCancelled else { return .cancelled }
            guard e.targetIsAlive() else { return .unavailable }
            guard e.clipboardVersion() == version else { return .clipboardChanged }
            if e.targetIsFrontmost() { return e.send() ? .pasted : .permissionDenied }
            // 7.1: ask again at 150 and 400 ms. A request made while a Space
            // switch or an Electron window is settling can be dropped, and the
            // paste then waited out its whole 1.5 s for nothing.
            if Self.reactivationAttempts.contains(index) { _ = e.activateTarget() }
            if index + 1 < attempts {
                do { try await wait() } catch { return .cancelled }
            }
        }
        return .activationTimedOut
    }
}
