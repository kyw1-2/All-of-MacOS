import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Tap membership debounce (crackle audit 3.3.2, follow-up). Every sync
/// (once a second, plus CoreAudio notifications) rewrote the tap description
/// whenever an app's set of process objects changed, and browsers' helper
/// processes come and go constantly; each rewrite can glitch the tap stream.
/// Pure and main-thread only.
public struct TapMembershipDebounce: Equatable {
    /// Syncs a changed membership must hold before it is applied.
    public static let confirmations = 2
    public private(set) var pending: Set<AudioObjectID>?
    public private(set) var seen = 0

    /// `proposed`: the app's process objects now; `current`: the tap's
    /// members; `outputting`: those (of either) whose
    /// kAudioProcessPropertyIsRunningOutput is set. Returns the membership to
    /// write now, or nil to leave the tap as it is.
    public mutating func propose(_ proposed: Set<AudioObjectID>, current: Set<AudioObjectID>,
                          outputting: Set<AudioObjectID>) -> Set<AudioObjectID>? {
        // A member that still produces output is never dropped.
        let effective = proposed.union(current.intersection(outputting))
        guard !effective.isEmpty, effective != current else { settle(); return nil }
        // A new member already playing joins at once: until it is in the
        // muted tap its audio plays natively, beside the captured copy.
        if !effective.subtracting(current).isDisjoint(with: outputting) { settle(); return effective }
        if pending == effective { seen += 1 } else { pending = effective; seen = 1 }
        guard seen >= Self.confirmations else { return nil }
        settle()
        return effective
    }

    /// The tap matches the app again (or a change was applied).
    public mutating func settle() { pending = nil; seen = 0 }

    public init(pending: Set<AudioObjectID>? = nil, seen: Int = 0) { self.pending = pending; self.seen = seen }
}
