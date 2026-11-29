import AppKit
import AVFoundation
import Synchronization

// 7.27: split out of SharedOutputRenderer.swift (one type per file).

/// macOS 14: the OSAtomic barrier forms are sequentially consistent
/// (<libkern/OSAtomicDeprecated.h>: memory_order_seq_cst), as in
/// AudioAtomicCounter's fallback; storage is allocated at init.
final class LegacySeqCstWord: AudioSeqCstStorage {
    private let value: UnsafeMutablePointer<Int64>
    init(_ initial: UInt64) { value = .allocate(capacity: 1); value.initialize(to: Int64(bitPattern: initial)) }
    deinit { value.deinitialize(count: 1); value.deallocate() }
    func load() -> UInt64 { UInt64(bitPattern: OSAtomicAdd64Barrier(0, value)) }
    func store(_ new: UInt64) { _ = exchange(new) }
    func exchange(_ new: UInt64) -> UInt64 {
        var old = OSAtomicAdd64Barrier(0, value)
        while !OSAtomicCompareAndSwap64Barrier(old, Int64(bitPattern: new), value) { old = OSAtomicAdd64Barrier(0, value) }
        return UInt64(bitPattern: old)
    }
}
