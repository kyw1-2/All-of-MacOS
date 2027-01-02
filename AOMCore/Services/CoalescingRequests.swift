import Foundation

public enum CoalescingRequestError: LocalizedError {
    case overloaded

    public var errorDescription: String? {
        "Too many recognition requests are waiting. Try again when a current request finishes."
    }
}

/// Shares an ongoing task per key; retains no completed answers. Keys may
/// hold input identity strongly until the actual work leaves the in-flight
/// table. Pending distinct keys are bounded too; an overloaded caller gets
/// an explicit failure rather than launching another untracked computation.
public actor CoalescingRequests<Key: Hashable, Value> {
    private typealias Reader = CheckedContinuation<Value, Error>
    private struct Request {
        let id: UUID
        let work: Task<Void, Never>
        var readers: [UUID: Reader]
        var acceptsReaders = true
    }
    private struct Pending {
        let compute: () async throws -> Value
        var readers: [UUID: Reader]
    }

    private let maximumInFlight: Int
    private let maximumQueued: Int
    private var inFlight: [Key: Request] = [:]
    private var pending: [Key: Pending] = [:]
    private var order: [Key] = []

    public init(maximumInFlight: Int, maximumQueued: Int = 24) {
        self.maximumInFlight = max(1, maximumInFlight)
        self.maximumQueued = max(0, maximumQueued)
    }

    public func value(for key: Key, compute: @escaping () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let reader = UUID()
        let value: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Cancellation may have occurred before this continuation
                // was installed, even if its cancellation handler ran.
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                if inFlight[key]?.acceptsReaders == true {
                    inFlight[key]?.readers[reader] = continuation
                    return
                }
                if pending[key] != nil {
                    pending[key]?.readers[reader] = continuation
                    return
                }
                if inFlight[key] == nil && inFlight.count < maximumInFlight {
                    begin(key, compute: compute, readers: [reader: continuation])
                    return
                }
                guard pending.count < maximumQueued else {
                    continuation.resume(throwing: CoalescingRequestError.overloaded)
                    return
                }
                pending[key] = Pending(compute: compute, readers: [reader: continuation])
                order.append(key)
            }
        } onCancel: {
            Task { await self.withdraw(reader, for: key) }
        }
        try Task.checkCancellation()
        return value
    }

    private func begin(_ key: Key, compute: @escaping () async throws -> Value, readers: [UUID: Reader]) {
        let id = UUID()
        let work = Task {
            let result: Result<Value, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await compute())
            } catch { result = .failure(error) }
            guard inFlight[key]?.id == id, let request = inFlight.removeValue(forKey: key) else { return }
            for waiter in request.readers.values { waiter.resume(with: result) }
            admitWaiting()
        }
        inFlight[key] = Request(id: id, work: work, readers: readers)
    }

    private func admitWaiting() {
        // A cancelled task can ignore cancellation until a system API
        // returns. Its key and worker slot stay occupied; other queued keys
        // which can run need not wait behind that same key.
        while inFlight.count < maximumInFlight,
              let next = order.firstIndex(where: { inFlight[$0] == nil }) {
            let key = order.remove(at: next)
            guard let request = pending.removeValue(forKey: key), !request.readers.isEmpty else { continue }
            begin(key, compute: request.compute, readers: request.readers)
        }
    }

    private func withdraw(_ reader: UUID, for key: Key) {
        if let waiter = inFlight[key]?.readers.removeValue(forKey: reader) {
            if inFlight[key]?.readers.isEmpty == true {
                inFlight[key]?.acceptsReaders = false
                inFlight[key]?.work.cancel()
            }
            waiter.resume(throwing: CancellationError())
            return
        }
        if let waiter = pending[key]?.readers.removeValue(forKey: reader) {
            if pending[key]?.readers.isEmpty == true {
                pending[key] = nil
                order.removeAll { $0 == key }
            }
            waiter.resume(throwing: CancellationError())
        }
    }
}
