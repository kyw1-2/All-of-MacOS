# AOM audio backend – next review (2027-01-02)

Baseline: `824bce48215821a1037907ac915a48bd168b035d`, cloud-only isolated workflow.
The following are source-proven failure paths and deterministic synthetic test
cases, **not** reproduced device incidents or measured latency improvements.

## A-01: An unobservable AirPlay timestamp is not a skipped playback cycle

- Before: `AirPlayPCMBridge.noteCycle` left its preceding sample time and
  frame count in place when the current timestamp was invalid. With 128-frame
  callbacks at sample times 0, unknown, 256, the third callback falsely
  detected a 128-frame hole even though the middle callback rendered PCM.
  `render` could skip queued source frames and start an unnecessary fade-in.
  An explicitly stopped/reinitialized AUHAL (including same-rate restart)
  similarly reused the previous time base.
- Correction: discard the comparison baseline for an invalid timestamp or
  frame count, nonconforming output buffer, nil output callback buffer, and
  an explicit stop/restart. Reconfiguration at a new rate clears the old
  queue and prior-rate fade state; a live size-only adjustment retains the
  clock baseline. Reject a timestamp outside the event counter's UInt64
  representation so even a finite malformed timestamp cannot trap during
  event logging. Preserve real gaps between consecutive valid timestamps and
  cumulative counters; do not infer missing samples from unknown time.
- Explicit AUHAL stop/uninitialize failure now returns failure before touching
  callback-owned state, format or restarting. The existing caller falls back
  through the native-playback recovery path.
- Source: `AllOfMacOS/Services/AirPlayOutputRenderer/AirPlayPCMBridge.swift`
  (configure/reconfigure, noteCycle, render), and
  `AirPlayOutputRenderer.swift` (callback setup, reconfigure).
- Synthetic regressions: valid→unknown→valid, real subsequent gap, NaN/
  infinity/unrepresentable timestamps, zero-frame callback, explicit clock
  reset, changed sample rate, live buffer-size change, and the render path's
  gap/skip/fade counters. No live renderer or audio device is started.

## A-02: Capture packet peaks must not survive a capture configuration change

- Before: `AppAudioTransport` retained `largestPacket` for its lifetime,
  while `updateSampleRate` and `setBufferedForAirPlay` started new capture
  generations and cleared the queue. AirPlay's buffering target uses frame
  counts, not clock-independent durations: for capacity 65,536, a 96 kHz
  8,192-frame packet forces the 16,384-frame cap. At a later 48 kHz clock,
  even ordinary 480-frame packets could not reduce the inherited target.
  The computed target remained 16,384 (341.3 ms) instead of the current
  80 ms floor of 3,840; that is configured buffering arithmetic rather than
  an observed end-to-end latency measurement.
- Correction: packet peak now has a capture-generation marker, reset/published
  by the existing single capture producer when entering the new generation.
  Readers use zero packet evidence if the generation doesn't match (including
  the interval before the first new packet). The render pull uses one target
  for start, steady-state, and backlog policy calculations. No retuning of
  the existing 80 ms floor, drift limits, cap, or local-output policy.
- Source: `AllOfMacOS/Services/AppAudioEngine/AppAudioTransport.swift`
  (capture state, targetFrames, capture, renderStream).
- Synthetic regression: 96 kHz oversized capture, 48 kHz transition before
  a fresh packet, normal fresh packet, larger new-generation packet, local
  transport and return to AirPlay. Test input is synthetic stereo constants.
- Scope: this corrects persistent packet evidence lifetime. It is not a claim
  of a fully transactional format/routing change concurrent with DSP callbacks;
  the existing rate/stereo/mode storage and SPSC queue-clear mechanism remain.
  Peak decay within the same configuration is not introduced without a
  measured jitter/latency tradeoff.

## Reference and scope

Apple's own [AudioTimeStamp](https://developer.apple.com/documentation/CoreAudioTypes/AudioTimeStamp)
and [sampleTimeValid](https://developer.apple.com/documentation/coreaudiotypes/audiotimestampflags/sampletimevalid)
distinguish the time fields' validity. AOM treats the absence of valid
sample time as unknown, not a discontinuity. Apple's
[AUHAL Technical Note TN2091](https://developer.apple.com/library/archive/technotes/tn2091/)
describes HAL output and format-dependent data/callback boundaries; its
[ASBD sample-rate reference](https://developer.apple.com/documentation/coreaudiotypes/audiostreambasicdescription/msamplerate)
gives the frame-clock basis for rate-dependent arithmetic. These are API
references, not a claim that the documentation prescribes this particular
AOM gap/queue policy; all corrections are independently implemented.

Reviewed selected capture and render transport, stereo queue/ring bounds,
AirPlay renderer stop/format recovery, capture timestamp continuity,
hardware volume confirmation/request lifetime, audio unit effect host and
rest/wake paths, plus earlier audit fixes. Initial and reconfiguration
AUHAL production callers bound sample rates and device frames already. No
additional hardware-format or DSP tuning based on speculation. Remaining
questions for CI/hardware: complete in-flight packet/queue epoch coordination,
same-generation transient packet overshoot, third-party effect behavior
with unusual pull sizes or buffer layouts, live device restart/recovery, and
callback budget under sustained load. Existing authorized Oracle evidence
was referenced through prior audit scope only; no new Oracle artifact was
required or accessed in this pass.

Verification: Git diff whitespace validation and targeted source review.
Four new XCTest methods in
`AllOfMacOSTests/AudioTimingGenerationTests.swift`; **not compiled or
executed here**, per repository CI-only build/test policy. No device, actual
audio, local Mac, CI trigger, push, release or installation.
