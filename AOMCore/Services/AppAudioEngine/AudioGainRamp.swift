import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Five-millisecond, sample-counted ramps stay continuous across callback sizes.
public struct AudioGainRamp {
    public private(set) var current: Float
    private var target: Float
    private var remaining = 0
    public init(_ value: Float) { current = value; target = value }
    public mutating func setTarget(_ value: Float) {
        guard value != target else { return }
        target = value
        remaining = 240
    }
    public mutating func next() -> Float {
        if remaining > 0 {
            current += (target - current) / Float(remaining)
            remaining -= 1
        }
        return current
    }
}
