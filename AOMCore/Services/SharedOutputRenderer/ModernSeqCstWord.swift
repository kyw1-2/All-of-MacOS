import AppKit
import AVFoundation
import Synchronization

// 7.27: split out of SharedOutputRenderer.swift (one type per file).

@available(macOS 15.0, *)
public final class ModernSeqCstWord: AudioSeqCstStorage {
    private let value: Atomic<UInt64>
    public init(_ initial: UInt64) { value = Atomic(initial) }
    public func load() -> UInt64 { value.load(ordering: .sequentiallyConsistent) }
    public func store(_ new: UInt64) { value.store(new, ordering: .sequentiallyConsistent) }
    public func exchange(_ new: UInt64) -> UInt64 { value.exchange(new, ordering: .sequentiallyConsistent) }
}
