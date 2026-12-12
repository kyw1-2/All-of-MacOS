# 7.49 · SwiftPM compiler cache eligibility, not a release switch

The [SE-0547 proposal](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0547-swiftpm-compilation-caching.md)
targets Swift 6.5. The [SwiftPM guide](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/PackageManagerDocs/Documentation.docc/BuildCaching.md)
requires Swift Build; the old backend named "native" ignores these settings.
The [standard xcode-27 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
in [AOM job 150591781792](https://github.com/kyw1-2/All-of-MacOS/actions/runs/48961568471/job/150591781792)
used Xcode 27.1 (27A9275), Swift 6.4. That job tested a different mechanism.
Do not equate a Swift compiler flag, a manifest/dependency cache, or a restored scratch tree with this API.

* Push the single experiment commit based on 5700abec to experiment/dot-749-native-cache-1212.
  An unsupported toolchain reports **SKIP**, not a timing win. Re-run on a newer standard image.
* Only on stable Swift and SwiftPM 6.5+ with the required public options, build a tiny two-target
  canary three times with empty scratch: seed, edited with local CAS, same edit with caching disabled.
  Require a matching Swift compile key and target replay remark for the unchanged target,
  plus the exact new program output. Missing or ambiguous evidence blocks the expensive test.
* After a passing canary, explicitly push that same commit to the branch with "-pair" appended.
  It repeats the gate, then runs at most three unsigned Release builds on one machine, capped at
  100 minutes total. No extra Xcode download, remote cache, restore, uploads, release or install.
  The isolated cache has a 2G end-of-build pruning target. No product workflow is changed.

Every SwiftPM command, including path lookups, uses a private, initially empty shared configuration
directory. The temporary packages do not inherit checkout-local configuration. Before compilation,
enable the cache in that disposable package and require the exact local settings: a disabled
configuration alone can hide plugin and remote service paths. The uncached control disables
the package setting and the build flag and must emit no compilation cache keys.

Use the **two edited** times, not the seed, for comparison. Both must embed the new 27-byte UI literal
and exclude the original despite identical source length and mtime. Binary hashes are observations,
not a reproducibility claim. Job summaries include local cache footprint, I/O counters, replay
diagnostics and wall time including compiler I/O. This is a single ordered pair; disk/page-cache
warming, setup cost and runner variation remain. Any cross-job transfer would need a separate
trust and cost study. Never use these diagnostics or products as release artifacts.
