# 7.49: does a sibling Swift target shorten the critical path?

This is an **experiment**, not a release change. The baseline is
`5700abec530896badf89a1e9369380916f3b9e4a`; the only source candidate is its direct child
`88cdf99571dfe2afe05773bc05948bdef198d260`. The profiler itself is not present in either
measured tree. No result has been assumed.

## What changed and why

AOMCore used to precede the app on the build path. Moving more code behind a *new*
dependency on Core would not test whether two independent libraries could overlap.
AOMTextProcessing is a sibling with no package dependencies: OCR recognition/fusion/layout,
calculator/Scratchpad math, and text comparison. The app supplies a settings snapshot and
keeps controllers, storage, hotkeys and UI. The original APIs used by other targets remain
available with direct imports; new package-facing OCR APIs use Swift 5.9
[package access](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0386-package-access-modifier.md).
The target stays under a tracked product source root, explicitly excluded from AOMCore.
The existing helper/extension source lists do not use these files.

| Swift inputs (wc -l, including comments) | base | pilot |
|---|---:|---:|
| AllOfMacOS | 193,793 | 193,219 |
| AOMCore, excluding the sibling | 33,897 | 31,157 |
| AOMTextProcessing | – | 3,329 (18 files) |

This removes only 0.30% of app lines and 8.1% of Core lines. Line counts are not time.
The better hypothesis is overlapping the smaller frontends and reducing the scope of
text implementation edits. The app still dominates; do not extrapolate to a large
ordinary UI or signed-release saving. This is not a repetition of the 319-line selection
math pilot or a rewrite of the 269-file Core boundary.

## Dispatch and budgets

The workflow is intentionally not on main. The switch is **creation** of exactly one
opt-in branch at the profiler commit, not a push to main or a manual release. Do not
force-push or delete an existing ref. Each Mac invocation first runs Python fixtures and
validates the two source SHAs on Linux. Updates to a ref do not retrigger the comparison.

| Ref suffix after `experiment/dot-749-module-` | SwiftPM invocations on one xcode-27 runner |
|---|---|
| `profile-1212` | Preflight only. No Mac runner. |
| `clean` | **Start here:** one Release pair, pilot then base. No other cases. |
| `reverse` | Only if the first pair warrants confirmation: base then pilot, two Release builds. |
| `warm-debug` | Only to investigate edit scope: one Debug pair, then UI, body and public API pairs. |
| `warm-release` | Expensive, explicit only: one reversed Release pair then UI and API pairs on the same scratch trees. Replaces, not in addition to, a reverse-only run. |

Initial launch from the reviewed harness branch:
```sh
git push origin HEAD:refs/heads/experiment/dot-749-module-clean
```

No background matrix, automatic follow-ups or retries. The candidate runs first to fail
fast on an invalid boundary before spending time on the baseline. Every pair is sequential
on the same machine with separate worktrees and initially empty scratch paths. Both
sides use `swift build -c <config> -j hw.ncpu` with verbose output and identical
`-Xswiftc -stats-output-dir` instrumentation. Compiler flags must show Release
`-O` and whole-module optimization, or Debug `-Onone`. No global cache is cleared.
No remote build cache, signing credentials, helpers, launch, DMG or publication. The only
uploaded files are JSON measurements. The timing is the SwiftPM command, not CI queue,
tests, packaging or total release time.

## Evidence and stop rules

* The job validates an executable and original/edited UI literal in its own scratch after
  every successful command. A same-size Statistics title edit uses a normal new mtime.
  In Debug a second edit changes a calculator function body without changing its API;
  the marker must reach the binary. The final edit adds an unused public calculator
  property to the same original source on each side. Its compiled module digest must change.
  Changes accumulate in disposable worktrees, one additional edit per step; order alternates
  between sides at each step. A fixed stats directory per side avoids invalidating builds
  by modifying compiler arguments. Only newly created stats are included.
* Driver wrappers (including Compilation Requirements) establish flags only. Project
  frontend JSON files supply per-target timer totals; SDKs and driver reports are excluded.
  Timers can overlap or nest and must **not** be summed into end-to-end time. The estimated
  intersection of Core/Text frontend intervals uses Swift's
  [stats filename timestamp](https://github.com/swiftlang/swift/blob/main/lib/Basic/Statistic.cpp)
  to file mtime, merging overlapping jobs within each target. It is a scheduling clue,
  not a measured speedup. Unknown intervals are not reported as zero. If flags, phase
  records, builds or product receipts are missing, no ratio is accepted for the pair.
* A single order is a screen only. Earlier back-to-back builds favored the second side
  by 16–17% (see `docs/design-7.38.md`, §6). If the candidate has no meaningful parallel
  work and loses clearly, stop; no automatic retry. If promising, confirm with opposite
  order on comparable hardware/toolchain and report both ratios and their geometric
  mean. A UI or public API regression and runtime costs must be considered separately.
* Before promotion, run normal tests including `AOMTextProcessingBoundaryTests` and check
  live OCR, launcher calculation, clipboard comparison and startup. Evaluate any future
  cache allowlist changes separately: the current signed cache knows only its original
  targets. No cache or signing policy is changed here. Do not merge the profiling harness
  into the product or infer that a development build passed release verification.
