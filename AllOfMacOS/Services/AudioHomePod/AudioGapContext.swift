import Foundation

// AOM 7.38 (the HomePod report of 2026-12-03): what the direct path writes
// into its event ring about a gap, packed to fit one record, and the hash a
// receiver is named by. 7.65: the incident ledger and stable-mode advisor
// that read them were recorded only, and left with the diagnostics file.

/// A receiver named by a short hash of its CoreAudio UID: the same on every
/// launch (FNV-1a; Swift's `Hasher` is seeded per process), and neither its
/// name nor any part of its UID is kept.
enum AudioReceiverKey {
    static func make(uid: String) -> String {
        guard !uid.isEmpty else { return "" }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in uid.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(format: "rx-%08llx", (hash >> 32) ^ (hash & 0xffff_ffff))
    }
}

/// One direct output gap as the IO thread saw it, in one ring record
/// (`.gapContext`) pushed when the gap's cycle ends, so that cycle's own
/// render time goes with it. Packing is arithmetic on literals only.
///   value  bits  0–23 missing frames · 24–51 callback interval (µs) ·
///          52–53 cause · 54 the cycle before was silent · 55 sample time valid
///   extra  bits  0–15 the tap's frames · 16–31 the cycle's frames ·
///          32–47 the cycle before's render time (µs) · 48–63 this cycle's (µs)
/// Every field saturates; `value` stays under 2⁵⁶, so the event log's signed
/// value carries it unchanged.
struct AudioGapContext: Equatable {
    var missingFrames = 0
    var intervalMicros = 0
    var cause: AirPlayGapCause?
    /// The output's last cycle before the gap was digital silence.
    var silentBefore = false
    var sampleTimeValid = true
    var inputFrames = 0
    var frames = 0
    var renderBeforeMicros = 0
    var renderAfterMicros = 0

    /// The tap delivered nothing in the gap's cycle.
    var inputMissing: Bool { inputFrames == 0 }

    /// IO thread: the gap's word.
    @inline(__always)
    static func packGap(missingFrames: Int, intervalMicros: UInt64, cause: UInt64,
                        silentBefore: Bool, sampleTimeValid: Bool) -> UInt64 {
        let missing: UInt64 = missingFrames > 0 ? UInt64(missingFrames) : 0
        var word = min(missing, 0xFF_FFFF)
        word |= min(intervalMicros, 0xFFF_FFFF) << 24
        word |= (cause & 3) << 52
        if silentBefore { word |= 1 << 54 }
        if sampleTimeValid { word |= 1 << 55 }
        return word
    }

    /// IO thread: the cycle's word.
    @inline(__always)
    static func packCycle(inputFrames: Int, frames: Int, renderBeforeMicros: UInt64, renderAfterMicros: UInt64) -> UInt64 {
        let input: UInt64 = inputFrames > 0 ? UInt64(inputFrames) : 0
        let cycle: UInt64 = frames > 0 ? UInt64(frames) : 0
        var word = min(input, 0xFFFF)
        word |= min(cycle, 0xFFFF) << 16
        word |= min(renderBeforeMicros, 0xFFFF) << 32
        word |= min(renderAfterMicros, 0xFFFF) << 48
        return word
    }

    /// "input 128 of 128 frames; render 31 µs before, 29 µs after; callback 24154 µs after the one before".
    var detail: String {
        var parts = [inputMissing ? "no input from the app" : "input \(inputFrames) of \(frames) frames",
                     "render \(renderBeforeMicros) µs before, \(renderAfterMicros) µs after",
                     "callback \(intervalMicros) µs after the one before"]
        if silentBefore { parts.append("silent before") }
        if !sampleTimeValid { parts.append("sample time invalid") }
        return parts.joined(separator: "; ")
    }
}

extension AudioGapContext {
    /// Decodes a `.gapContext` record.
    init(value: UInt64, extra: UInt64) {
        self.init(missingFrames: Int(value & 0xFF_FFFF), intervalMicros: Int(value >> 24 & 0xFFF_FFFF),
                  cause: AirPlayGapCause(rawValue: value >> 52 & 3), silentBefore: value >> 54 & 1 == 1,
                  sampleTimeValid: value >> 55 & 1 == 1, inputFrames: Int(extra & 0xFFFF), frames: Int(extra >> 16 & 0xFFFF),
                  renderBeforeMicros: Int(extra >> 32 & 0xFFFF), renderAfterMicros: Int(extra >> 48 & 0xFFFF))
    }

    /// The record's two words (tests and replays).
    var packed: (value: UInt64, extra: UInt64) {
        let value = Self.packGap(missingFrames: missingFrames, intervalMicros: UInt64(max(0, intervalMicros)),
                                 cause: cause?.rawValue ?? 0, silentBefore: silentBefore, sampleTimeValid: sampleTimeValid)
        let extra = Self.packCycle(inputFrames: inputFrames, frames: frames,
                                   renderBeforeMicros: UInt64(max(0, renderBeforeMicros)),
                                   renderAfterMicros: UInt64(max(0, renderAfterMicros)))
        return (value, extra)
    }
}
