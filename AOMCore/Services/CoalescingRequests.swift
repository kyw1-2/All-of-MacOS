import Foundation

/// Shares an ongoing task per key; retains no completed answers. Keys may
/// hold input identity strongly until the task leaves the in-flight table.
public actor CoalescingRequests<Key: Hashable, Value> {
    private let maximumInFlight: Int
    private var inFlight: [Key: Task<Value, Error>] = [:]

    public init(maximumInFlight: Int) {
        self.maximumInFlight = max(0, maximumInFlight)
    }

    public func value(for key: Key, compute: @escaping () async throws -> Value) async throws -> Value {
        if let running = inFlight[key] { return try await running.value }
        // Keep the gate bounded. At capacity, an unrelated request keeps
        // its baseline execution behavior without occupying another slot.
        guard inFlight.count < maximumInFlight else { return try await compute() }
        let task = Task { try await compute() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }
}
