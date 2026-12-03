import Foundation

/// 7.27: a value shared between threads behind a lock. Replaces the
/// `nonisolated(unsafe)` flags and counters that one thread wrote and another
/// read (a data race, even where a stale value was harmless), and the
/// one-off NSLock boxes several files declared for the same job.
public final class AOMLocked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    /// Reads and changes the value in one step.
    @discardableResult
    public func withValue<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock(); defer { lock.unlock() }
        return try body(&stored)
    }
}
