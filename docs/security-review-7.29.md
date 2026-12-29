# AOM 7.29 — security review of the 7.29.0 tree

Reviewed 2026-11-29 on `feat/7.29` ecf4c95 (7.29.0), from the public repository. Static review only: the review
host is Linux, so nothing here was built, run or signed. Every Swift file touched was syntax-checked with
`swift-frontend -parse` (Swift 6.0.3); type-checking and the tests need macOS (`swift test`). Status words as in the
other ledgers: **done** (in this change), **open** (not in this change, with the reason), **checked** (read, no change).

Scope: all 799 Swift files were pattern-scanned (process launches, `sh -c`, AppleScript sources, sockets and
listeners, distributed notifications, unarchivers, web views, SQL and predicate strings, format strings, `try!`,
extended attributes, every URL host); the files named below were read line by line.

## 1. Fixed in this change

| # | Sev. | Finding | Where | Fix |
|---|---|---|---|---|
| S1 | Medium | **Unpacked files lost the download mark.** AOM's two own extractors wrote plain new files, so an installer package, disk image or document inside an archive that came from a browser opened without Gatekeeper's check. Archive Utility and `ditto -x -k` (Folder Rules' Extract) pass `com.apple.quarantine` on, and `FolderRulesImageOptimizer` already carries it to its copies; AOM is unsandboxed with no `LSFileQuarantineEnabled`, so macOS adds nothing | `AOMArchive.extract` (7.29), `ZipArchive.extract` (7.5) | `AOMQuarantine`: the archive's mark is read once and put on every file and every folder made (a bundle is a folder), with the user-approved flag cleared (approving an archive never approves a program inside it) |
| S2 | Low | **A link already in the chosen folder was followed.** Archives extracts straight into a folder the user picks (often Downloads). `createDirectory(withIntermediateDirectories:)` walked through an existing link `docs → elsewhere`, and only the last path component was tested for being a link. The ZIP sheet has refused this since 7.6 (Codex Z03); the 7.29 extractor did not | `AOMArchive.extract` | folders are made one level at a time with `lstat` (a link or a file in the way: the entry is skipped and named); the file itself is created with `O_EXCL \| O_NOFOLLOW` instead of `createFile` + reopen |
| S3 | Low | **No limit on what an archive unpacks to.** The ZIP sheet checks the picked total against the free space (Codex Z01/Z02); the 7.29 extractor wrote until the disk was full (a 7z or tar.xz of zeros is a few kB) | `AOMArchive.extract` | bytes written are counted (headers can understate) against the free space less the ZIP sheet's reserve; past it the cut-off file is removed and `Failure.noRoom` says why |
| S4 | Low | **Join opened any link type.** `meetingLink` checked only the host. Location and notes come from whoever sent the invitation, and Join opens the link with one click from the full-screen alert: `file://zoom.us/…` is a file link whose path is a local one whatever the host says, `ssh://zoom.us` belongs to another app (what `NSWorkspace` does with each was not tried on a Mac) | `PaletteSchedule.meetingLink` | http(s) and the meeting apps' own schemes (`zoommtg`, `zoomus`, `msteams`) only |
| M1 | Low | **The "known connections" set only grew** while new-connection alerts were on (the audit's unbounded-cache scan looked at dictionaries named cache; this is a `Set`) | `ConnectionMap.noticeNew` | `remembered(_:adding:limit:)`: past 20,000 pairs it starts again from the connections open now |
| B1 | Bug | **Converted photos came out on their side.** Convert Media wrote the stored pixels and dropped the EXIF orientation; every other image path in AOM reads with `kCGImageSourceCreateThumbnailWithTransform` | `MediaConverter.image` | pixels are turned upright when the orientation is 2…8; an upright image is read as before |
| B2 | Bug | **An archive saved inside a folder it packs listed itself** (the file exists as soon as the writer opens it, so the walk found it) | `AOMArchive.create` | the destination is left out of its own entries |
| B3 | Bug | **Free space could read as 0 on external and network disks.** `volumeAvailableCapacityForImportantUsage` is 0 (not nil) on volumes that don't report it, so the fallback never ran and the ZIP sheet's room check (now shared by Archives, S3) would refuse to unpack there. Unverified on a Mac; the change is neutral on the startup volume, where that figure is the larger one | `ZipArchive.availableSpace` | the larger of the two figures |
| C1 | Low | **Every job of the release workflow held a write token**, including the one that hands the signing key to a third-party action | `release.yml` | `contents: read` for the workflow; `contents: write` only on `publish` (no third-party action, no key) |
| C2 | Medium | **The action that receives the signing key was pinned to a tag** (`@v7`), which its owner can move | `release.yml` | pinned to commit `288b8ec9…` (v7.2.0, resolved through the GitHub API on the review day) |
| C3 | Low | **Workflow inputs were written into the script text** (`"${{ inputs.sizes }}"` inside `run:`); a quote ran as shell. Only people with write access can dispatch it | `ui-snapshots.yml` | passed through `env:` |

Tests: `AllOfMacOSTests/AOMSecurityReview729Tests.swift` (the mark on files and folders from all three written
formats and from the ZIP sheet; the approved flag cleared; no mark from a local archive; the link in the chosen folder; the archive inside its
own folder; the allowance and a real stop with the cut-off file removed; meeting link schemes; the bounded set; a
40 × 20 photo with orientation 6 converted to 20 × 40; and `workflowProblems`, a line-by-line convention check that
every workflow keeps C1–C3: no workflow-wide write token where secrets are read, third-party actions named by
commit, no input or event text inside a script).

Checked on the review host (Swift 6.0.3, standard library only): the pure functions (`AOMQuarantine.inherited`,
`writeAllowance`, `remembered`, `needsUprighting`, `workflowProblems` against the six workflows before and after)
ran with the expected results; `AOMArchive.swift` and `AOMQuarantine.swift` type-check against stand-in
declarations of the Foundation and libarchive calls they make. That is not a build.

## 2. Open — each needs a decision or a Mac

| # | Sev. | Finding | Why not in this change |
|---|---|---|---|
| O1 | High | **No hardened runtime** (SEC-12, "kept" in `refactor-7.27.md`). Nothing in the signature stops `DYLD_INSERT_LIBRARIES` on the app binary (read from `build-and-sign.sh:92`, not tried on a Mac), so any process of the same user can run code as AOM: its Accessibility, Screen Recording, Input Monitoring and microphone grants, its keychain items (2FA secrets, API keys, the clipboard key) and the root helper, whose `setCodeSigningRequirement` then proves nothing. `AudioUnitEffectHost` also loads third-party components in-process from `~/Library/Audio/Plug-Ins` | A build and signing change that must be tried on a Mac: static libwebp (the reason given for keeping it), Audio Units out of process or `disable-library-validation`, `--options runtime` on the app, the XPC service, the helper and the three extensions, the `automation.apple-events` and `device.camera` entitlements beside the three already there. Spec: the review report § 4, SPEC-1 |
| O2 | Medium | **Capture links run without asking and without the one-a-second limit** that `AOMAutomationLink` commands have: `aom://capture-fullscreen`, `record-screen`, `capture-text`, `stop-recording` … from any app or page. A process with no Screen Recording grant can have AOM capture and then read the result from the clipboard or the save folder | A product decision (deck keys and scripts use these links, as CleanShot's do): a switch, a limit, or a first-time question per source. SPEC-2 |
| O3 | Medium | **API keys follow the address in UserDefaults.** The key is in the keychain; the base URL it is sent to is `AOMAIBaseURL_<provider>`, which any process of the user can rewrite (`defaults write`) | Needs a settings change (remember the host a key was saved for, ask again when it differs; warn on plain http beyond this Mac). SPEC-3 |
| O4 | Low | **ScriptRunner checks its caller by pid** (`kSecGuestAttributePid`), which can be reused between the check and the connection. The helper uses `setCodeSigningRequirement`, the audit-token form | The service is inside the bundle (only AOM's launchd domain reaches it), and `build-runner.sh` would need the requirement helper compiled in; untested here |
| O5 | Low | **Archives drops the executable bit and links inside the archive**, so an unpacked app or script does not run. Safe today by accident; once permissions are kept, S1 is what protects it | A feature (SPEC-4): keep `archive_entry_perm` masked to 0755/0644, links only when they resolve inside the folder |
| O6 | Low | **Network Connections › Quit signals a pid from a 3-second-old list**; the pid may belong to another process by then | Compare the process start time before the signal |
| O7 | Info (**measured, partly done in 7.29.1**: a lone `x.txt.gz` fails with "Unrecognized archive format"; the Files menu now offers only `x.tar.gz` and the like; raw support stays in SPEC-4) | `AOMArchive.openableExtensions` (ecf4c95) offers `.gz`, `.bz2`, `.xz`, `.zst`, `.lzma`, but `archive_read_support_format_all` has no raw format: a single compressed file that isn't a tar fails with "unrecognized archive format" | Unverified on a Mac. Either add `archive_read_support_format_raw` (the entry is named `data`; name it after the archive) or drop those extensions |

## 3. Checked, no change

- **Root helper** (`HardwareHelper/main.swift`, `HardwareHelperProtocol.swift`, `BatteryCarePolicy.FanCurve`): console
  user only, the requirement pins the leaf certificate, three methods taking a battery mode and a fan preset or a
  validated five-point curve (25–90 °C, 500–20,000 rpm, rising), a 30-second lease, Auto restored at 90 °C, under
  thermal pressure, before sleep and on disconnect. Nothing else is reachable as root. Its weak point is O1.
- **Links** (`AOMAutomationLink`, `AOMCaptureDeepLink`, `AOMSharedImages`): strict parsing (no user, port, fragment,
  path, duplicate or unknown keys), Named Triggers ask (Return means Don't Run, the checked trigger is the one run),
  shared images only from the extension's staging folder. See O2 for the capture commands.
- **MCP socket** (`ClipboardMCPServer`): 0600 in a 0700 folder, `getpeereid`, a token on the first line, 16
  connections, 5 s to authenticate, 4 MB lines, bounded output with a stall deadline, `SO_NOSIGPIPE`.
- **Secrets (updated after 8.17)**: clipboard history uses AES-GCM. Its key is a 0600 regular file inside the user's
  0700 `Application Support/AllOfMacOS/Keys` directory, named `clipboard-history.key` (`ClipboardArchiveEncryption`), not an active Keychain
  entry. When no file exists, an old login Keychain item can be migrated once; an invalid file is not replaced.
  Key and archive are not automatically excluded from backups: a backup that holds both can open the history,
  so protect the backup itself. These permissions do not defend against other code running as the same user.
  Lazy blobs are checked against SHA-256 (`ClipboardBlobVault`); TOTP uses RFC 6238 (D2/D3 fixes present)
  and API keys remain in the Keychain.
- **Administrator and shell paths**: `SystemToolsCommand.administratorScript` (every argument shell-quoted, then
  escaped for AppleScript), argument arrays everywhere else; the only `sh -c`/`zsh -c` strings are constants or
  names from a fixed list (`AppRelaunch`, `AOMAI.shellEnvironment`).
- **AI tools** (`AOMAILocalTools`): read-only, scoped per question, credential folders and key files refused after
  links are resolved, `.env` values and secret-shaped text masked.
- **Web view** (`ClipboardPrivateLinkPreview`): opt-in, no JavaScript, non-persistent store, http(s) only.
- **Disk images** (`FolderRulesDiskImageInstaller`): `ditto` keeps the quarantine of what it copies; the same
  bundle identifier is required before replacing; licence and password images are left to Finder.
- **Update script** (`scripts/auto-update-mac.sh`): asset digest from the API, same leaf certificate as the
  installed app and its XPC service, staged copy verified before the swap, roll-back copy kept.
- **Workflows**: GitHub-hosted runners (the `xcode-27` label is not self-hosted), pull requests get a read token and
  no secrets, the signed build uses no cache, the prerelease publisher re-checks the run it follows.

## 4. Applied (7.29.1)

Applied as is (`git am`) on ecf4c95, then checked on macOS 27 before CI: a scratchpad harness built from the patched
`AOMArchive.swift`, `AOMQuarantine.swift` and `AOMPathPolicy.swift` against the system libarchive — S1 mark on files
and folders for ZIP/7z/tar.xz and the approved flag cleared, S2 a `docs → elsewhere` link skipped with nothing
written through it, B2 no self entry, S3 stop and cut-off file removed for all three formats, real free space read
on the startup volume (important 114.5 GB, plain 105.0 GB). `workflowProblems` on the six workflows: 0; on the
ecf4c95 copies of `release.yml` and `ui-snapshots.yml`: exactly C1, C2, C3. B1: a 4000 × 3000 JPEG with orientation
6 comes out 3000 × 4000. The pinned `import-codesign-certs` commit is what `v7` and `v7.2.0` name today.

## 5. Outside review of 7.29.1 (7.29.2)

A second reading of the 7.29.1 tree (D1–D10 and R1–R4 re-checked; D6 confirmed as not a defect) named four more
problems. Each was reproduced on macOS 27 before the fix, with a scratchpad harness built from the real
`AOMArchive.swift`, `AOMQuarantine.swift`, `AOMPathPolicy.swift` and `FileDiff.swift` against the system libarchive.

| # | Claim | Measured before | Fix | After |
|---|---|---|---|---|
| P1 | Compare Files' Myers trace copies the whole frontier every step | 20,000 + 20,000 different lines: **911 MB** peak after the 5 s budget (the reviewer's port: 2.3 GB) | `TextDiff.diff` drops the shared start and end, keeps 2d + 3 positions per step and stops at 8 M positions (64 MB, d ≤ 2,827); files over 1 M lines aren't compared | 83 MB peak, refused in 0.03 s; 3,000 random pairs rebuild both sides with the same edit count as before; 50 k lines with two edits in 0.01 s |
| P2 | `create` cut `base.path.count + 1` characters | `/Users` under `/` became `sers` | `relativePath(of:under:)` by path components | `Users`; a sibling sharing a prefix (`/ab` under `/a`) refused |
| P3 | tar hard links come out as empty files (inference) | **Partly wrong**: a bsdtar hard link has file type 0, so 7.29.1 left it out ("links and special files") rather than writing it empty. **cpio (newc) did lose data**: it puts the data on the last name, so `orig.txt` came out 0 bytes | A link without data becomes a copy of the file it names when that file was unpacked here (else it's named in "left out"); a link carrying the data also refills the empty earlier name | tar, tgz and cpio: both names hold the text |
| P4a | `list` stopped at 100,000 silently | — | `listing(_:limit:)` says `truncated`; the window says it shows the first 100,000 and Extract All still unpacks every entry | 3 of 5 → truncated; 6 of 6 → not |
| P4b | one entry `open()` failing stopped the whole extraction | a 307-character name threw `write` and nothing after it was unpacked | the entry is left out with `strerror` ("File name too long"); a write error mid-file still stops, removing the partial file | the next file is unpacked |
| P4c | a protected ZIP came out 0644 | `locked.zip` 0644 under umask 022 | `chmod 0600` right after libarchive opens it; protected entries unpack 0600 | 0600 / 0600; plain archives keep 0644 |

Found while checking P4b: **a repeated entry name under `/private/tmp` (or `/private/var`) was skipped as "outside
the folder"**. Once the first copy existed, `standardizedFileURL` turned `/private/tmp/…` into `/tmp/…`, which no
longer started with the root's path. `safeRelativePath` already refuses `..` and absolute paths, so the target is
now compared unstandardized; the second copy is `a 2.txt`.

The 7.29.1 harness (S1–S3, B2, O7) passes unchanged on the new code. Tests: `AllOfMacOSTests/AOM7292Tests.swift`.
