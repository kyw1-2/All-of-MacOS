# 7.69 — Changes you can see before you commit

This pass finishes the outstanding interaction work after the 7.68 redesign. Prefer a visible, stable target and a confirmed result over speculative status.

- **Launcher and power.** Text entry owns its keys while composing. A deferred action belongs to one presentation and one destination. Keep Awake accepts a bounded duration and uses the same scheduler as the preset durations. Requesting a charge limit doesn't mark it as applied.
- **Files and rules.** A shelf action either names its selected items or explicitly names the whole scope. Missing files remain visible. A rule's saved version and its draft are distinct; the preview, authorization and execution all refer to the same reviewed identities.
- **Menu bar and tiling.** Let a user move settle before automatic reconciliation. Bounded retries report unresolved moves; don't repeat a physical drag against an unverified target. The panel stays in the anchor display's visible frame, including after it resizes. A zone set previews before it writes.
- **Capture and clipboard.** OCR doesn't activate a new window, signal blank results as success or automatically upload its input capture. Recording does not show a region outline unless the stream excludes the app. File clips reveal all of their represented files together. Swatch text sits on an opaque sample with the higher-contrast ink.
- **Audio.** Present one status for the selected output route, keep volume and Effects usable at narrow widths, and use one rounding-aware step for keyboard and VoiceOver.

## Behavioral references

Existing Oracle Ghidra evidence informed the interaction choices, not the implementation. Rechecked menew's key dispatch (function `0x10038c0d8`), SaneBar's settle and unresolved signals (`0x10012d150`, `0x100132d98`), Audio Hijack's display-state vocabulary (`0x100012e90`) and Capso's recording border anchors (`0x10024cd08`, `0x10024cda4`). AOM uses its own state, copy and UI. No competing app code is included.

Real hardware interaction still needs live verification: Hangul IME across apps, physical menu-bar drag after wake/display changes, audio output remove/reconnect, and the recording outline on displays with different scales. CI preview renders check layout, not those hardware behaviors.
