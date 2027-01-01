import AppKit
import Combine
import os

private let writerLog = AOMApp.log("storage")

/// One file written off the main thread, one write at a time, the newest
/// state last. A write superseded by a newer one before it starts is
/// skipped (its state is already stale). `beforeWrite` lets the tests slow
/// a write down.
public final class AOMLatestWriter: @unchecked Sendable {
    public let url: URL
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var generation = 0
    public var beforeWrite: (@Sendable (Int) -> Void)?
    /// Told on the writer's queue of a write that failed, once until one
    /// succeeds again: a full disk lost the notes without a word (9.3.1).
    public var onFailure: (@Sendable (Error) -> Void)?
    /// On the queue only.
    private var hasFailed = false
    private let center: NotificationCenter
    private var termination: NSObjectProtocol?

    public init(url: URL, center: NotificationCenter = .default) {
        self.url = url
        self.center = center
        queue = DispatchQueue(label: "com.kyw.allofmacos.writer.\(url.lastPathComponent)", qos: .utility)
        termination = center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.flush()
        }
    }

    deinit { if let termination { center.removeObserver(termination) } }

    /// `encode` runs on the writer's queue, so large snapshots don't stall the caller.
    public func write(_ encode: @escaping @Sendable () throws -> Data) {
        let mine = lock.withLock { generation += 1; return generation }
        queue.async { [self] in
            guard lock.withLock({ generation == mine }) else { return }
            beforeWrite?(mine)
            do {
                let data = try encode()
                // 7.27: chats quote clipboard, window and screen text: 0700 / 0600.
                try AOMAtomicFileStore.write(data, to: url)
                hasFailed = false
            } catch {
                let fileName = url.lastPathComponent
                writerLog.error("Couldn't save \(fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                if !hasFailed { hasFailed = true; onFailure?(error) }
            }
        }
    }

    @discardableResult public func flush() -> Bool { queue.sync { !hasFailed } }
}
