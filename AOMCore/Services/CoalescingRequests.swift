import Foundation

/// Shares an ongoing task per key; retains no completed answers. Keys may
/// hold input identity strongly until the task leaves the in-flight table.
public actor CoalescingRequests<Key: Hashable, Value> {
    private struct Request {
        let id: UUID
        let work: Task<Void, Never>
        var readers: [UUID: CheckedContinuation<Value, Error>]
    }

    private let maximumInFlight: Int
    private var inFlight: [Key: Request] = [:]

    public init(maximumInFlight: Int) {
        self.maximumInFlight = max(0, maximumInFlight)
    }

    public func value(for key: Key, compute: @escaping () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        if inFlight.count >= maximumInFlight, inFlight[key] == nil { return try await compute() }
        let reader = UUID()
        let value: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if inFlight[key] != nil {
                    inFlight[key]?.readers[reader] = continuation
                    return
                }
                let id = UUID()
                let work = Task {
                    let result: Result<Value, Error>
                    do { result = .success(try await compute()) }
                    catch { result = .failure(error) }
                    // A new request may already be reading the same crop.
                    guard inFlight[key]?.id == id, let request = inFlight.removeValue(forKey: key) else { return }
                    for waiter in request.readers.values { waiter.resume(with: result) }
                }
                inFlight[key] = Request(id: id, work: work, readers: [reader: continuation])
            }
        } onCancel: {
            Task { await self.withdraw(reader, for: key) }
        }
        try Task.checkCancellation()
        return value
    }

    private func withdraw(_ reader: UUID, for key: Key) {
        guard let waiter = inFlight[key]?.readers.removeValue(forKey: reader) else { return }
        if inFlight[key]?.readers.isEmpty == true { inFlight.removeValue(forKey: key)?.work.cancel() }
        waiter.resume(throwing: CancellationError())
    }
}
