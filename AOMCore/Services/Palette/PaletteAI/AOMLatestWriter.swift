import AppKit
import Combine
import os

private let writerLog = AOMApp.log("storage")

// 7.27: split out of PaletteAI.swift (one type per file).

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

    public init(url: URL) {
        self.url = url
        queue = DispatchQueue(label: "com.kyw.allofmacos.writer.\(url.lastPathComponent)", qos: .utility)
    }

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
            } catch {
                let fileName = url.lastPathComponent
                writerLog.error("Couldn't save \(fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func flush() { queue.sync {} }
}
