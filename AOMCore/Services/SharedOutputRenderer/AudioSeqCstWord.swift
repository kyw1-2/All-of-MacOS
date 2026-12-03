import AppKit
import AVFoundation
import Synchronization

// 7.27: split out of SharedOutputRenderer.swift (one type per file).

/// A 64-bit word whose loads, stores and exchanges are all sequentially
/// consistent: one total order that keeps each thread's program order.
/// `AudioAtomicCounter` loads acquire and stores release, which lets a
/// load complete before an earlier store to another word is visible; the
/// hazard-pointer hand-off (`AppAudioRenderBus.adoptEffect`) relies on
/// exactly that store-then-load order on both sides. Lock-free and
/// allocation-free after init, so the render thread may use it.
public final class AudioSeqCstWord {
    private let storage: AudioSeqCstStorage
    public init(_ initial: UInt64 = 0) {
#if canImport(Synchronization)
        if #available(macOS 15.0, *) { storage = ModernSeqCstWord(initial); return }
#endif
        storage = LegacySeqCstWord(initial)
    }
    public func load() -> UInt64 { storage.load() }
    public func store(_ value: UInt64) { storage.store(value) }
    /// Stores `value` and returns the value it replaced.
    @discardableResult public func exchange(_ value: UInt64) -> UInt64 { storage.exchange(value) }
}
