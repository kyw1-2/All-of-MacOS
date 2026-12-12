# Swift Build cache proof (7.46 only)

The signed cache currently looks for `scratch/build.db` and strips products in
`*/release`. A Swift Build layout with its database in
`out/Intermediates.noindex/XCBuildData` and products in `out/Products` would
not satisfy that contract. **Do not fix this by changing just the DB check.**
This experiment does not change any signed workflow, WMO setting or release gate.

## Opt-in CI

Use only the reviewed experiment commit directly based on `5c34d11f78a2`.
The workflow rejects changes to product or release inputs. There is no
default-branch, PR or tag trigger. Each of these exact branch pushes is separate:

| Branch | Work on one Apple silicon runner after Linux fixtures |
|---|---|
| `experiment/aom746-cache-proof-fixtures` | None; synthetic fixtures only |
| `experiment/aom746-cache-proof` | Original clean, reconstructed exact match |
| `experiment/aom746-cache-proof-ui` | Seed, edited reconstructed, edited clean |
| `experiment/aom746-cache-proof-ui-v2` | Same order, strict generated-header pairing |
| `experiment/aom746-cache-proof-ui-reverse` | Seed, edited clean, edited reconstructed |

This tests **reconstruction**, not the cost of a no-op in an intact scratch.
After seeding, discard the entire scratch, including the executable. Only the
approved compiler files and a checked SQLite rule database can be copied into
the same path. The inventory (hash, size, nanosecond mtime) lives in memory;
no external manifest, cache action, signing identity, product, archive or
artifact upload participates. The new scratch may have different inodes.
A family mismatch, unexpected file, invalid DB, symlink, damaged copy or stale
UI marker fails the trial instead of silently timing a retry as a cache hit.

Recognized driver metadata (source lists, output maps, protocol names, ABI
JSON and module maps) is restricted to exact module-specific paths and
checked before staging. Compiler responses, arbitrary JSON and task commands
are not restored. The trial reports declared SwiftDriver files missing from
the allowlist by extension, without exporting the build manifest.

Only the exact generated AOMCore module-map header may use the arm64
architecture wrapper. After checking the Swift 6.4 generator and module
header guards, require the entire file to match the raw compiler header
or that same header between the exact arm64 prologue and epilogue.

The UI mutation has the original byte count and modification time. The key
comes from source **contents**. On an app change, drop all app objects and
keep only SDK/native PCMs named by Core's compiler receipt. Require a newly
produced binary containing the edited literal, not the original. Verify the
source is restored afterwards.

## Decision

Inspect the job summary: time to save, restore and build, bytes staged,
remaining object counts by target, and the paired ratios. A slower result is
still a measurement; no retained Swift objects or a stale product is a failure.
An exact match does not establish a UI-edit gain. Alternate both edit orders
before interpreting apparent savings; a clean scratch does not reset SDK or OS
caches. A local copy includes **no** archive or network cost and does not prove
reuse across hosts. Before any promotion, test those costs and freshness on
isolated unsigned runners, then separately review a main-only trust boundary,
new cache namespace, verified provenance, kill switch and cold fallback. Do
not feed an experimental or PR-generated snapshot into a signing job.
