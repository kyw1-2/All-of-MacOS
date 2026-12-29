#!/bin/bash
# CI only: give every tracked file the time of the last commit that touched
# it. actions/checkout stamps every file with the checkout time, which makes a
# restored .build cache look stale and recompiles all 560+ sources; with
# commit times, the Swift driver's incremental build recompiles only what
# changed since the cached build. Needs the full history (fetch-depth: 0).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
python3 - <<'PY'
import os, subprocess
seen = set()
tracked = set(subprocess.run(["git", "ls-files", "-z"], capture_output=True, check=True).stdout.decode().split("\0"))
tracked.discard("")
# A merge may keep a file from either parent. Without the per-parent diffs,
# the first name found can be from the other side and a restored .build may
# reuse that parent's object for different contents (9.6.3, RemoteSync.swift).
log = subprocess.run(["git", "log", "--topo-order", "-m", "--format=@%ct", "--name-only", "--no-renames", "-z"],
                     capture_output=True, check=True).stdout.decode()
stamp = None
for token in log.replace("\n", "\0").split("\0"):
    if not token:
        continue
    if token.startswith("@") and token[1:].isdigit():
        stamp = int(token[1:])
        continue
    if stamp is not None and token in tracked and token not in seen:
        seen.add(token)
        try:
            os.utime(token, (stamp, stamp), follow_symlinks=False)
        except FileNotFoundError:
            pass
print(f"restored modification times of {len(seen)} of {len(tracked)} tracked files")
PY

# On cache hits, timestamps derived from two independent commits can collide
# (same second, same length, different contents). The previous build records
# the *tree* that actually supplied its inputs. Touch real changed paths against
# that revision, not the merge base. An unknown cache is disposable, not proof.
if [ "$#" -gt 0 ]; then
  python3 - "$1" <<'PY'
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

scratch = Path(sys.argv[1])
if scratch.as_posix() not in (".build", ".build-release") or scratch.is_symlink():
    raise SystemExit("Unexpected CI scratch path")
receipt = scratch / ".aom-source-revision-v1"
head = subprocess.check_output(["git", "rev-parse", "HEAD"]).decode().strip()
old = ""
if receipt.is_file() and not receipt.is_symlink() and receipt.stat().st_size <= 65:
    old = receipt.read_bytes().decode("ascii", "ignore").strip()
if scratch.exists():
    if not re.fullmatch(r"[0-9a-f]{40}", old) or subprocess.run(
        ["git", "cat-file", "-e", old + "^{commit}"], stderr=subprocess.DEVNULL
    ).returncode:
        print("Discarding CI scratch without a known source revision")
        shutil.rmtree(scratch)
    elif old != head:
        paths = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", old, head])
        touched = 0
        for path in paths.split(b"\0"):
            if path and os.path.lexists(path):
                os.utime(path, None, follow_symlinks=False)
                touched += 1
        print(f"Fresh timestamps for {touched} inputs changed since {old[:12]}")
scratch.mkdir(exist_ok=True)
receipt.write_text(head + "\n")
PY
fi
