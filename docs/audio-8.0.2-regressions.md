# 8.0.1 audio control regression follow-up

Scope: `fix/8.0.2-audio-regressions`, based on signed 8.0.1 (`80e6818b`). Released in 8.1.1 through the reviewed integration branch. Build and test on CI, not on the user's MacBook.

The HomePod crackle plan (`AOM-오디오-크랙-근본해결-명세서.md`) concerns missed real-time IO, competing clocks, render-buffer underruns, and tap topology. B12 concerns *pending UI/media-key commands*, not that PCM queue. B1 changes only explicit volume intent; B2 changes snapshot freshness, not the Output Runner topology. Leave the experimental overrun logging, tap retirement and eventual Output Runner on their separate workstream.

- **B1:** upward volume intent on a known muted device must write a safe, intended scalar and confirm it before touching mute. After writing, confirm scalar and mute on the same still-current output. Lower/equal/request failure cannot unmute. An explicit unmute on a zero-scalar route first uses the device's valid saved nonzero value. Only a missing value uses the approved fallback (output 50%, input 80%); malformed values and a saturated adjustment are not implicit permission to unmute. Stale identity remains failure rather than aiming at the new default.
- **B2:** exact default output UID/object ID and audio device generation still establish freshness. Unknown transport is not an identity mismatch; two contradictory known transports are. Graph construction that requires transport evidence is still a separate gate.
- **B12:** keep the active hardware operation fenced to its original identity. Bound pending volume commands, combine only adjacent same-direction increments for the same output, and keep absolute writes, mute and direction changes as barriers. A failed or discarded operation must not report success.

Verification levels: deterministic CI covers intent, queuing and route identity, not audible delivery, physical HomePod/DDC confirmations, or HomePod crackle A/B. No physical device, sound level, microphone setting or playback is changed by this verification.
