import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Counts only actual transport underflows/trim events, never exact-zero PCM
/// samples: naturally quiet music must not trigger a mute/tap restart.
public struct AudioCrackleRecoveryPolicy {
    private var previous: (underruns: UInt64, trims: UInt64, captureGaps: UInt64)?

    public mutating func observe(underruns: UInt64, trims: UInt64, captureGaps: UInt64,
                          active: Bool) -> Bool {
        defer { previous = (underruns, trims, captureGaps) }
        guard active, let previous,
              underruns >= previous.underruns, trims >= previous.trims,
              captureGaps >= previous.captureGaps else { return false }
        return underruns - previous.underruns >= 3 ||
               trims - previous.trims >= 2 ||
               captureGaps - previous.captureGaps >= 3
    }

    public init() {}
}
