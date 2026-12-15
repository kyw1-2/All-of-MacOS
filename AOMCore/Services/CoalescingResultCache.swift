import Foundation

/// 8.0.2 (Ghidra, TextSniper `RecognitionExecutionGate` 0001700 row 46 and its
/// result cache, 0000800 rows 61/67): one expensive computation per key.
/// A second caller asking for a key that is already being computed awaits the
/// same work instead of starting it again, and a finished value is reused
/// from a small LRU until it is evicted or `removeAll()` is called. Failures
/// are not cached.
public actor CoalescingResultCache<Key: Hashable, Value> {
    private var cache: BoundedLRUCache<Key, Value>
    private var inFlight: [Key: Task<Value, Error>] = [:]
    public private(set) var computations = 0

    public init(countLimit: Int) {
        cache = BoundedLRUCache(countLimit: countLimit)
    }

    public func value(for key: Key, compute: @escaping () async throws -> Value) async throws -> Value {
        if let hit = cache[key] { return hit }
        if let running = inFlight[key] { return try await running.value }
        computations += 1
        let task = Task { try await compute() }
        inFlight[key] = task
        do {
            let value = try await task.value
            inFlight[key] = nil
            cache.insert(value, forKey: key)
            return value
        } catch {
            inFlight[key] = nil
            throw error
        }
    }

    public func removeAll() {
        cache = BoundedLRUCache(countLimit: cache.countLimit)
    }
}
