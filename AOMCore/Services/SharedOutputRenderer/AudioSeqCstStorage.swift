import AppKit
import AVFoundation
import Synchronization

// 7.27: split out of SharedOutputRenderer.swift (one type per file).

public protocol AudioSeqCstStorage: AnyObject {
    func load() -> UInt64
    func store(_ value: UInt64)
    func exchange(_ value: UInt64) -> UInt64
}
