"""Unsigned CI only. Never launch, upload, sign or persist any product."""
from collections import Counter
from pathlib import Path
import hashlib
import json
import os
import re
import subprocess
import tempfile
import time

APP = "AllOfMacOS"
EDIT = Path("AllOfMacOS/Views/StatisticsView.swift")
TITLE = b"Totals and Most-Used Inputs"
MARK = b"AOM746_TIMING_EDITED_38C2E1"
MODULES = ("AOMCore", APP, "AOMMenuBarNative")


def report(line):
    print(line)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print(line + "  ", file=out)


def target(path):
    for part in path.parts:
        for module in MODULES:
            if part == module + ".build" or part.startswith(module + ".swiftmodule"):
                return module
    return "other"


def inventory(root):
    objects = {}
    layout = Counter()
    for path in root.rglob("*"):
        rel = path.relative_to(root)
        if path.name == "build.db" or path.name in MODULES:
            layout[str(rel)] += 1
        if path.suffix in (".swiftmodule", ".o", ".dSYM", ".a", ".pcm"):
            layout[str(rel.parent / ("*" + path.suffix))] += 1
        if path.suffix == ".o" and path.is_file():
            st = path.stat()
            objects[rel] = (st.st_ino, st.st_mtime_ns, st.st_size)
    return objects, layout


def trace_summary(path):
    # Only complete task events. Don't mix parent SwiftCompile tasks with
    # nested frontend commands, or count driver planning and module emission.
    try:
        if path.stat().st_size > 128 * 1024 * 1024:
            return "N/A (trace too large)"
        events = json.loads(path.read_bytes())
        if isinstance(events, dict):
            events = events.get("traceEvents")
        if not isinstance(events, list):
            return "N/A (unrecognized format)"
        buckets = {"SwiftCompile": [], "frontend": [], "Ld": []}
        for event in events:
            if not isinstance(event, dict) or event.get("ph") != "X":
                continue
            name = str(event.get("name", "")).strip()
            if re.match(r"^SwiftCompile(?:$| )", name):
                key = "SwiftCompile"
            elif re.match(r"^Ld(?:$| )", name):
                key = "Ld"
            elif re.search(r"(?:^|/)swift-frontend\s", name) and " -c " in name:
                key = "frontend"
            else:
                continue
            if not all(isinstance(event.get(k), (float, int)) for k in ("ts", "dur")):
                continue
            label = name + " " + str(event.get("args", {}))
            mod = next((m for m in MODULES if re.search(r"(?:-module-name |in target '?)" + m + r"\b", label)), "unknown")
            buckets[key].append((event["ts"], event["dur"], mod))
        parts = []
        for key in ("SwiftCompile" if buckets["SwiftCompile"] else "frontend", "Ld"):
            rows = buckets[key]
            if rows:
                span = max(t + d for t, d, _ in rows) - min(t for t, _, _ in rows)
                parts.append(f"{key} {dict(Counter(m for _, _, m in rows))}, first-to-last span {span/1e6:.3f}s")
            else:
                parts.append(key + " N/A")
        return "; ".join(parts)
    except (OSError, ValueError, TypeError, OverflowError, RecursionError):
        return "N/A (unsupported or missing trace)"


def compile_phase(label, root, edited, previous=None):
    # Sample only descendants of swift build. Presence estimates are NOT CPU
    # times or sums: simultaneous tasks count once and subsecond tasks may hide.
    args = ["swift", "build", "-c", "release", "--scratch-path", str(root)]
    jobs = subprocess.check_output(["sysctl", "-n", "hw.ncpu"], text=True).strip()
    seen = Counter()
    log = root.parent / (label + ".log")
    report("### " + label)
    trace = root.parent / (label + ".json")
    usage = subprocess.check_output(["swift", "build", "--help-hidden"], text=True).split()
    flag = next((f for f in ("--trace-events-file", "--experimental-trace-events-file") if f in usage), None)
    extra = [flag, str(trace)] if flag else []
    with log.open("wb") as stream:
        start = time.monotonic()
        proc = subprocess.Popen(args + ["-j", jobs, "-v"] + extra, stdout=stream,
                                stderr=subprocess.STDOUT)
        while proc.poll() is None:
            try:
                proc.wait(timeout=1)
            except subprocess.TimeoutExpired:
                rows = subprocess.check_output(["ps", "-axo", "pid=,ppid=,comm="],
                                               text=True, errors="replace")
                children = {}
                for row in rows.splitlines():
                    parts = row.split(None, 2)
                    if len(parts) == 3:
                        pid, parent, cmd = parts
                        children.setdefault(parent, []).append((pid, Path(cmd).name))
                pending, active = [str(proc.pid)], set()
                while pending:
                    for pid, name in children.get(pending.pop(), []):
                        pending.append(pid)
                        if name in ("swift-frontend", "clang", "ld", "ld-classic", "ld64"):
                            active.add(name)
                seen.update(active)
        elapsed = time.monotonic() - start
    report(f"SwiftPM wall {elapsed:.2f}s, exit {proc.returncode}; ~1s process samples "
           f"(overlap possible, missing = unobserved): {dict(seen)}")
    report(f"Trace complete events ({flag or 'unsupported'}): {trace_summary(trace)}")
    tasks = Counter()
    with log.open(errors="replace") as stream:
        for line in stream:
            if "builtin-Swift-Compilation -- " in line:
                module = re.search(r"-module-name (\w+)", line)
                if module:
                    tasks[module[1]] += 1
                    flags = re.findall(r"(?<!\S)-(?:Osize|O|Onone|(?:no-)?whole-module-optimization|wmo)(?!\S)", line)
                    print(module[1], "ordered flags:", flags)
            if line.lstrip().startswith("Ld "):
                tasks["Ld"] += 1
            if "error:" in line and proc.returncode:
                print("compiler:", line.split("error:", 1)[1][:240].strip())
    report(f"Verbose Swift compilation / Ld task lines (not file counts): {dict(tasks)}")
    if proc.returncode:
        raise RuntimeError("SwiftPM failed")
    binary = (Path(subprocess.check_output(args + ["--show-bin-path"], text=True).strip()) / APP).resolve()
    rel = binary.relative_to(root.resolve())
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise RuntimeError("missing executable")
    data = binary.read_bytes()
    if not data or (MARK in data) != edited or (not edited and TITLE not in data):
        raise RuntimeError("unexpected UI literal in executable; freshness unproven")
    digest = hashlib.sha256(data).hexdigest()
    report(f"Verified {'edited' if edited else 'original'} literal: `{rel}`, {len(data)} bytes, SHA256 {digest}")
    objects, layout = inventory(root)
    counts = Counter(target(p) for p in objects)
    changes = Counter(target(p) for p, stamp in objects.items()
                      if previous is None or previous.get(p) != stamp)
    report(f"Objects {dict(counts)}, new/rewritten by inode/mtime/size {dict(changes)}")
    if previous is None:
        report(f"Root build.db exists: {(root / 'build.db').is_file()}. Layout (up to 60 groups):")
        for path, count in sorted(layout.items(), key=lambda item: ("build.db" not in item[0], item[0]))[:60]:
            report(f"- `{path}` × {count}")
    return binary, objects, elapsed


def main():
    branch = os.environ["GITHUB_REF_NAME"]
    prefix = "experiment/aom746-warm-probe"
    if os.environ.get("GITHUB_ACTIONS") != "true" or branch not in (prefix, prefix + "-layout", prefix + "-full"):
        raise SystemExit("CI probe branches only")
    original = EDIT.read_bytes()
    if original.count(TITLE) != 1 or MARK in original:
        raise RuntimeError("unexpected fixture")
    report(f"Commit {os.environ['GITHUB_SHA']}. Local scratch reuse only; no cross-run restore or packaging.")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as temp:
        scratch = Path(temp) / "warm"
        _, prior, cold = compile_phase("original-cold", scratch, False)
        product, prior, noop = compile_phase("original-noop", scratch, False, prior)
        report(f"No-op / original cold: {noop/cold:.3f} (product retained)")
        if branch.endswith("-layout"):
            return
        try:
            EDIT.write_bytes(original.replace(TITLE, MARK))
            product.unlink()  # Only this job's verified temporary executable.
            _, _, warm = compile_phase("edited-warm", scratch, True, prior)
            if branch.endswith("-full"):
                _, _, clean = compile_phase("edited-cold", Path(temp) / "clean", True)
                report(f"Edited warm / edited clean: {warm/clean:.3f}. Single pair, warm first; "
                       "new scratch does not reset system or SDK caches.")
        finally:
            EDIT.write_bytes(original)


if __name__ == "__main__":
    main()
