"""Opt-in, unsigned, single-runner proof of the compiler-only cache candidate."""
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile
from time import monotonic

from aom_build_cache import APP, CORE, CORE_HEADER, DB, MERGED_HEADER, OBJECTS, Snapshot, require, source_keys

BRANCH = "experiment/aom746-cache-proof"
EDIT = Path("AllOfMacOS/Views/StatisticsView.swift")
TITLE = b"Totals and Most-Used Inputs"
MARK = b"AOM746_TIMING_EDITED_38C2E1"  # same length, same mtime


def report(line):
    print(line, flush=True)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print(line + "  ", file=out)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def stamps(root):
    result = {}
    for folder, module in OBJECTS.items():
        for path in (root / folder).glob("*.o"):
            st = path.lstat()
            result[module, path.name] = (st.st_ino, st.st_mtime_ns, st.st_size)
    return result


def build(label, root, args, edited):
    require(not os.path.lexists(root / "out/Products"), "existing Products tree")
    before = stamps(root)
    report(f"### {label}")
    log = root.parent / (label + ".log")
    start = monotonic()
    with log.open("wb") as stream:
        run = subprocess.run([*args, "-v"], stdout=stream, stderr=subprocess.STDOUT)
    seconds = monotonic() - start
    tasks = Counter()
    with log.open(errors="replace") as stream:
        for line in stream:
            if "builtin-Swift-Compilation -- " in line:
                match = re.search(r"-module-name (\w+)", line)
                if match:
                    tasks[match[1]] += 1
            if line.lstrip().startswith("Ld "):
                tasks["Ld"] += 1
            if run.returncode and "error:" in line:
                print("compiler:", line.split("error:", 1)[1][:200].strip())
    report(f"SwiftPM {seconds:.2f}s; exit {run.returncode}; verbose compilation / Ld lines: {dict(tasks)}")
    run.check_returncode()
    binary = (Path(output(*args, "--show-bin-path")) / APP).resolve(strict=True)
    rel = binary.relative_to(root.resolve())
    require(rel == Path("out/Products/Release") / APP and binary.is_file()
            and os.access(binary, os.X_OK), "unexpected or missing executable")
    data = binary.read_bytes()
    require((MARK in data) == edited and (TITLE in data) != edited, "stale or missing UI marker")
    report(f"Fresh {'edited' if edited else 'original'} literal in newly linked {rel}; "
           f"SHA256 {hashlib.sha256(data).hexdigest()}")
    after = stamps(root)
    retained = Counter(k[0] for k, s in before.items() if after.get(k) == s)
    report(f"Objects after build: {dict(Counter(k[0] for k in after))}; "
           f"unchanged by inode/mtime/size: {dict(retained)}")
    return seconds, retained


def coverage(snapshot):
    """Read diagnostic metadata only; never stage the manifest or commands."""
    for path in (snapshot.scratch / DB.parent).glob("*.xcbuilddata/manifest.json"):
        if path.is_symlink() or path.parent.is_symlink() or path.stat().st_size > 64 * 1024 ** 2:
            continue
        data = json.loads(path.read_bytes())
        mode = data.get("client", {}).get("file-system", "unknown")
        mode = mode if mode in ("device-agnostic", "checksum-only", "default") else "unknown"
        direct = set()
        for label, command in data.get("commands", {}).items():
            if "SwiftDriver Compilation" not in label:
                continue
            for item in command.get("inputs", []) + command.get("outputs", []):
                p = Path(item)
                if snapshot.scratch in p.parents and p.is_file():
                    direct.add(p.relative_to(snapshot.scratch))
        missing = direct.difference(snapshot.files)
        report(f"Swift Build file-system mode: {mode}. Staged {len(direct) - len(missing)}/{len(direct)} "
               f"direct driver files. Outside the allowlist "
               f"by suffix: {dict(Counter(p.suffix for p in missing))}.")


def experiment(root, branch):
    scratch = root / "scratch"
    jobs = output("sysctl", "-n", "hw.ncpu")
    args = ["swift", "build", "-c", "release", "--scratch-path", str(scratch), "-j", jobs]
    context = json.dumps([str(Path.cwd()), args, platform.machine(), output("xcodebuild", "-version"),
                          output("swift", "--version"), output("xcrun", "--sdk", "macosx", "--show-sdk-path"),
                          output("xcrun", "--sdk", "macosx", "--show-sdk-build-version")])
    edited = branch != BRANCH
    original = EDIT.read_bytes()
    stamp = EDIT.stat().st_mtime_ns
    require(original.count(TITLE) == 1 and MARK not in original and len(MARK) == len(TITLE),
            "unexpected edit fixture")
    report(f"Commit {os.environ['GITHUB_SHA']}; no upload, remote restore, signing or packaging.")
    seed, _ = build("seed-cold", scratch, args, False)
    report(f"Root build.db exists: {(scratch / 'build.db').is_file()}; "
           f"Swift Build {DB} exists: {(scratch / DB).is_file()}")
    start = monotonic()
    snapshot = Snapshot.capture(scratch, root / "candidate", *source_keys(Path.cwd(), context))
    saved = monotonic() - start
    size = sum(x[0] for x in snapshot.files.values())
    report(f"Staged {len(snapshot.files)} intermediates, {size / (1024 ** 2):.1f} MiB, "
           f"verified copy {saved:.2f}s. **No Products tree.**")
    if MERGED_HEADER in snapshot.files:
        delta = snapshot.files[MERGED_HEADER][0] - snapshot.files[CORE_HEADER][0]
        report(f"Validated the AOMCore compatibility header pair (wrapper: {delta} bytes).")
    coverage(snapshot)
    report(f"Core receipt identified {len(snapshot.imports)} staged SDK/native imports.")
    cold = seed
    try:
        if edited:
            EDIT.write_bytes(original.replace(TITLE, MARK))
            os.utime(EDIT, ns=(stamp, stamp))
        order = ["restored", "cold"] if edited else ["restored"]
        if branch.endswith("-reverse"):
            order.reverse()
        for label in order:
            # Discard this job's entire scratch, including executable, dSYM,
            # link inputs and build metadata, even for the 'restored' case.
            shutil.rmtree(scratch)
            if label == "cold":
                cold, _ = build("edited-cold", scratch, args, True)
                continue
            start = monotonic()
            state = snapshot.restore(*source_keys(Path.cwd(), context))
            restored = monotonic() - start
            require(state == ("core-only" if edited else "exact"), "wrong restore mode")
            report(f"Reconstructed {state} scratch: {restored:.2f}s")
            warm, kept = build(state + "-restored", scratch, args, edited)
        report(f"Same-source restored / clean: {warm / cold:.3f} (compiler only); "
               f"{(warm + restored) / cold:.3f} including restore; "
               f"{(warm + restored + saved) / cold:.3f} charging one save too.")
        report("One local copy pair, no network costs. New scratch does not clear system/SDK caches. "
               "Unchanged objects are an observation, not a signed-release speedup.")
        require(kept[CORE] > 0 and (edited or kept[APP] > 0),
                "candidate did not retain expected Swift objects; do not promote")
    finally:
        if edited:
            EDIT.write_bytes(original)
            os.utime(EDIT, ns=(stamp, stamp))


if __name__ == "__main__":
    branch = os.environ.get("GITHUB_REF_NAME")
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("GITHUB_EVENT_NAME") == "push"
            and branch in (BRANCH, BRANCH + "-ui", BRANCH + "-ui-v2", BRANCH + "-ui-reverse")
            and platform.machine() == "arm64", "opt-in Apple silicon Actions branches only")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as tmp:
        experiment(Path(tmp), branch)
