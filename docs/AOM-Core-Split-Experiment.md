# AOM core split experiment: Files and Folder Rules services in AOMCore

2026-12-13 · branch `exp-core-files-rules` · merged in 7.55.0

## What moved

21 service files (about 6,900 lines) under `Services/Files` and `Services/FolderRules` moved from the `AllOfMacOS`
target to `AOMCore`. No SwiftUI view moved; `FilesModule` and `FolderRulesModule` stay in the app as glue.

Back-references into app-only code were cut three ways:

- pure helpers moved down: `AOMUIPreview`, `AOMSyntheticKeys`, `AOMCheckedFile`;
- `AOMAppHooks`, closures the app sets first thing in `AOMLauncher.main` (`AOMAppHooks+Install.swift`): the
  automation gate and pause, the master switch, the Files dialog panel, opening the Files page, the screenshot
  folder preference, running an automation, the administrator prompt, the Folder Rules status tile and the HUD;
- `FolderRulesMessage.Tone`, which the page maps to `AOMTone`.

Under `swift test` `main()` never runs, so the hooks keep their inert defaults.

## Measurements (CI, `AOM release-build timing`)

Runs 49105228632, 49105243727 and 49113075042 (base 7.54.0 `3b346428`, head the move). Each side built clean,
then rebuilt after one edit. Object counts are the files each rebuild rewrote.

| Rebuild after | Base | Head |
|---|---|---|
| a UI-only commit, release | 1,129 / 1,089 / 1,085 s | 925 / 895 s |
| the same, debug | 123 / 85 / 96 s | 104 / 105 / 88 s |
| a member added in a lower-layer file, debug | 496 / 505 / 495 s | 493 / 452 / 433 s |
| nothing (clean release) | 1,289 / 1,336 s | 1,083 / 1,434 s |

After the UI-only commit, AOMCore rewrote 0 of its 296 objects on the head (0 of 272 on the base): it is reused
either way. The release rebuild is still whole-module for the app target, so what shrank is the app module it
recompiles — 578 objects before, 558 after — and the rebuild is about 17 % faster. Debug and clean builds sit within
the runners' noise.

## Verdict

Go. Releases restore `.build` (release.yml), so a release that changes only screens takes the faster path. The
earlier move of 33,400 lines left the clean release time unchanged; this one is measured on the incremental path
instead. The next candidates are services that change rarely and that views call but do not shape.
