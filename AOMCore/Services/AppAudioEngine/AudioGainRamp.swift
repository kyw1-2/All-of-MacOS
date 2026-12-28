import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// Five-millisecond, sample-counted ramps stay continuous across callback sizes.
///
/// 7.38 (AOMCore): the app's mixer calls `next()` three times a frame on the
/// render thread. `@inlinable` keeps it inlined in that loop across the module
/// boundary, as it was while both lived in one module.
public struct AudioGainRamp {
    @usableFromInline var value: Float
    @usableFromInline var target: Float
    @usableFromInline var remaining = 0
    @inlinable public var current: Float { value }
    @inlinable public var isSettled: Bool { remaining == 0 }
    public init(_ value: Float) { self.value = value; target = value }
    public mutating func setTarget(_ value: Float) {
        guard value != target else { return }
        target = value
        remaining = 240
    }
    @inlinable
    public mutating func next() -> Float {
        if remaining > 0 {
            value += (target - value) / Float(remaining)
            remaining -= 1
        }
        return value
    }
}
