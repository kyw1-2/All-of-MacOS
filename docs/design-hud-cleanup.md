# Feedback HUD cleanup

This branch uses the 2026-12-15 revised HUD instructions. It is based on signed 8.0.1 (`80e6818b`) and is not merged, released or installed.

## Boundary

Baseline: 284 explicit calls to `GestureHUD.shared.show(` in 77 Swift files. The four generic gesture-event publishers, call-site wrappers and separate functional windows are not additional explicit calls in that count. Only two standalone calls are removed as proved redundant: Quick Access image replacement (the image in the card updates) and Scenes conversion (the new automation appears in the same sheet). Other feedback routes use the central presentation policy; removing historical omission-prone failures wholesale would hide operational problems.

- Default **Failures Only**. **Off** suppresses automatic feedback; **All Feedback** has independent switches for value, gesture and completed feedback. User-directed Show HUD and existing capture countdown are intentional output, subject to privacy and menu suppression. Gesture success is never needed solely because a hotkey fired if its window/app/Space result is already visible.
- Never change, intercept for suppression, or hide the system's native volume/brightness OSD. AOM's own value feedback is only for a result it controls without competing confirmation and uses the affected display where available.
- Neither an audio deadline notice nor crackle-risk diagnostics become a popup. The sanitized `dot/airplay-crackle` log stays on its own branch; existing Audio status remains inline. Distinguish a real capture/processing error with actionable impact (for example preserved recording originals) from advice about process load. There was no separate crackle-only HUD to remove in the baseline.
- One nonactivating, mouse-transparent HUD panel for compact feedback; never transfer focus. Keep interactive recording/capture/approval and text-recognition tools separate. No raw clipboard QR payload, share token, or similar unnecessary content in a transient label. Keep a Retry action in the surface that owns the operation, not in an unfocusable HUD.
- Keep the panel's resolved screen while visible; use the real AOM menu item anchor by default and screen safe areas in all positions. Reuse the same panel for successive values and dismiss 1.2 seconds after the last request.
- Full-screen/privacy-sensitive and menu-tracking states suppress this feedback. VoiceOver announcement, reduced opacity effects and opaque material fallback are independent from keyboard focus.

## Verification and constraints

- XCTest uses an injected clock and typed actions for hide/show/replacement decisions. The CI preview records the AppKit panel and focus state, light/dark at the actual minimum window, a single window for ten value steps and none for twenty repeated visible window actions. It does not claim the runner executed a user's real TextEdit session or screen share.
- Own-capture gates cover AOM pixel capture/recording. Apple's [window sharing setting](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none) is legacy; setting `.none` is not evidence that Zoom, QuickTime or any other third party omitted the panel. [ScreenCaptureKit content filtering](https://developer.apple.com/documentation/screencapturekit/sccontentfilter) applies to the capture AOM owns. No unrelated application is polled or manipulated for a detection heuristic.
- References: [Raycast HUD](https://developers.raycast.com/api-reference/feedback/hud), [Raycast Toast](https://developers.raycast.com/api-reference/feedback/toast), [BetterDisplay OSD](https://betterdisplay.pro/guide/interface-reference/settings/keyboard/osd/), [SlimHUD](https://github.com/AlexPerathoner/SlimHUD), and [CleanShot Quick Access](https://cleanshot.com/features). The supplied decompilation summary informed behavior; no independent access to the shared artifact was available.
