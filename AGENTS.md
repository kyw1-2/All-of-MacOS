# All of MacOS — agent guide

A native macOS utility app (SwiftUI with AppKit at the edges), built as a Swift package (`Package.swift`,
target `AllOfMacOS`, tests in `AllOfMacOSTests`).

- **UI work:** read [DESIGN.md](DESIGN.md) first. It is the current design rulebook (the Line colours world,
  page structures, tokens, the rules the tests hold and the rules that were retired). Ledgers with the reasoning
  are in `docs/design-7.*.md`.
- **Build and test on CI only**, never on the development MacBook: `gh workflow run tests.yml --ref <branch>`;
  screenshots of every page: `gh workflow run ui-snapshots.yml --ref <branch>`.
- **Releases:** pushing `main` runs `.github/workflows/release.yml`, which builds, signs and publishes the DMG.
  Never create a release by hand.
- **AOM never jumps in front:** show a window with `AOMOverlayActivation.present`, ask with `runModal`, open a file
  picker with `begin` or `beginSheet`. Coming forward any other way raises the main window over the app at work;
  `scripts/test_app_activation.py` finds it.
- **Commits:** stage files by name; other agents may work in the same checkout.
- **Secrets:** never put keys, tokens or passwords in code, docs, logs or commits.
