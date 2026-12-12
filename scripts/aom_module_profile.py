"""Unsigned, exact-ref, one-runner SwiftPM comparison. Never use a signing/cache path."""
from collections import Counter, defaultdict
from hashlib import sha256
import json
import math
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile
import time

BASE = "5700abec530896badf89a1e9369380916f3b9e4a"
CANDIDATE = "88cdf99571dfe2afe05773bc05948bdef198d260"
REFS = {"base": BASE, "pilot": CANDIDATE}
APP, CORE, TEXT = "AllOfMacOS", "AOMCore", "AOMTextProcessing"
UI = Path("AllOfMacOS/Views/StatisticsView.swift")
OLD = b"Totals and Most-Used Inputs"
NEW = b"AOM749_TIMING_EDITED_38C2E1"
BODY_OLD = b"guard let input = normalized(text) else { return nil }"
BODY_MARK = b"AOM749_DEBUG_BODY_74963"
API = {"base": Path("AOMCore/Services/Palette/AOMCalculator.swift"),
       "pilot": Path("AOMCore/TextProcessing/Calculation/AOMCalculator.swift")}
BRANCH = "experiment/dot-749-module-"
MODES = {"clean", "reverse", "warm-debug", "warm-release"}
HARNESS = (".github/workflows/aom-module-profile.yml", "scripts/aom_module_profile.py",
           "scripts/test_aom_module_profile.py", "docs/ci-module-profile.md")
STAT = re.compile(r"^stats-(\d+)-swift-frontend-(AllOfMacOS|AOMCore|AOMTextProcessing)-")
FLAG = re.compile(r"(?<!\S)-(?:O|Osize|Onone|Ounchecked|wmo|whole-module-optimization|no-whole-module-optimization)(?=\s|$)")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def output(*args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def report(line):
    print(line, flush=True)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
        print(line + "  ", file=stream)


def guard():
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("GITHUB_EVENT_NAME") == "push"
            and os.environ.get("GITHUB_REPOSITORY") == "kyw1-2/All-of-MacOS", "experiment CI only")
    branch = os.environ["GITHUB_REF_NAME"]
    require(branch in {BRANCH + mode for mode in MODES | {"profile-1212"}}, "unknown branch")
    require(output("git", "rev-parse", "HEAD") == os.environ["GITHUB_SHA"] and
            output("git", "rev-parse", CANDIDATE + "^") == BASE, "wrong pinned revisions")
    subprocess.run(["git", "merge-base", "--is-ancestor", CANDIDATE, "HEAD"], check=True)
    subprocess.run(["git", "diff", "--exit-code", "--quiet", CANDIDATE, "HEAD", "--", ".",
                    *[":!" + path for path in HARNESS]], check=True)
    for side, sha in REFS.items():
        text = subprocess.check_output(["git", "show", f"{sha}:{UI}"])
        require(text.count(OLD) == 1 and NEW not in text, "UI probe no longer unambiguous")
        api = subprocess.check_output(["git", "show", f"{sha}:{API[side]}"])
        require(api.count(BODY_OLD) == 1 and BODY_MARK not in api, "body probe no longer unambiguous")
    require(output("git", "rev-parse", f"{BASE}:{API['base']}") ==
            output("git", "rev-parse", f"{CANDIDATE}:{API['pilot']}"), "API inputs differ")
    return branch[len(BRANCH):]


def driver_flags(lines):
    # Swift Build can put WMO on the requirements task. This is a flags check,
    # not a count of frontends; the latter come from the compiler's JSON files.
    flags = defaultdict(set)
    for line in lines:
        if not any(marker in line for marker in ("builtin-Swift", "swiftc ", "swift-frontend ")):
            continue
        match = re.search(r"(?:^|\s)-module-name\s+(AllOfMacOS|AOMCore|AOMTextProcessing)(?:\s|$)", line)
        if match:
            flags[match[1]].update(FLAG.findall(line))
    return {module: sorted(found) for module, found in flags.items() if found}


def validate_flags(flags, modules, config):
    for module in modules:
        actual = set(flags.get(module, []))
        valid = (actual == {"-Onone"} if config == "debug" else
                 "-O" in actual and len(actual) >= 2 and actual <= {"-O", "-wmo", "-whole-module-optimization"})
        require(valid, f"cannot verify {config} optimization for {module}: {sorted(actual)}")


def phases(paths):
    # Swift's Statistic.cpp records a microsecond start timestamp and a module
    # in the filename. Only count project frontends, never driver wrappers/SDKs.
    totals, intervals = defaultdict(Counter), defaultdict(list)
    for path in sorted(paths):
        match = STAT.match(path.name)
        if not match:
            continue
        module = match[2]
        values = json.loads(path.read_text())
        for key, seconds in values.items():
            if key.startswith("time.") and key.endswith(".wall") and isinstance(seconds, (int, float)):
                require(math.isfinite(seconds) and seconds >= 0, "invalid phase timer")
                label = key[5:-5]
                if label.startswith("swift-frontend." + module + "-"):
                    label = "frontend-total"
                totals[module][label] += seconds
        start = int(match[1]) / 1_000_000
        end = path.stat().st_mtime_ns / 1_000_000_000
        if 0 <= end - start < 12_000:
            intervals[module].append((start, end))
    # Duration of intersection of the two *unions*, even with several
    # overlapping frontend jobs per target. This is not a CPU-time saving.
    events = sorted((stamp, name, delta) for name in (CORE, TEXT)
                    for a, b in intervals[name] for stamp, delta in ((a, 1), (b, -1)))
    active, last, overlap = Counter(), None, 0.0
    for stamp, name, delta in events:
        if last is not None and active[CORE] and active[TEXT]:
            overlap += stamp - last
        active[name] += delta
        last = stamp
    return ({name: {k: round(v, 4) for k, v in timers.most_common(16)}
             for name, timers in totals.items()},
            round(overlap, 3) if intervals[CORE] and intervals[TEXT] else None)


def swiftmodule_hash(scratch, module):
    files = set()
    for match in scratch.rglob(module + ".swiftmodule"):
        if match.is_dir():
            files.update(match.glob("*.swiftmodule"))
        elif match.is_file():
            files.add(match)
    require(files, "no compiled module receipt for " + module)
    return sorted({sha256(path.read_bytes()).hexdigest() for path in files})


def edit(source, side, stage):
    if stage == "ui":
        path = source / UI
        contents = path.read_bytes()
        require(contents.count(OLD) == 1 and NEW not in contents, "bad UI fixture")
        path.write_bytes(contents.replace(OLD, NEW))
    elif stage == "body":
        path = source / API[side]
        contents = path.read_bytes()
        require(contents.count(BODY_OLD) == 1 and BODY_MARK not in contents, "bad body fixture")
        path.write_bytes(contents.replace(BODY_OLD, b'guard text != "' + BODY_MARK + b'", ' + BODY_OLD[6:]))
    elif stage == "api":
        with (source / API[side]).open("a") as stream:
            stream.write("\nextension AOMCalculator { public static var aomBoundaryProbe749: Int { 749 } }\n")


def build(folder, side, stage, config, jobs):
    source, scratch, stats = folder / "All-of-MacOS", folder / "scratch", folder / "stats"
    target = TEXT if side == "pilot" else CORE
    if stage == "clean":
        require(not scratch.exists(), "scratch must start empty")
        stats.mkdir()
    before = swiftmodule_hash(scratch, target) if stage == "api" else None
    edit(source, side, stage)
    # The path passed to the driver must be stable across edits. Changing it
    # for each probe would invalidate the cache we are trying to measure.
    previous = set(stats.glob("stats-*.json"))
    args = ["swift", "build", "-c", config, "-j", jobs, "--scratch-path", str(scratch)]
    log = folder / (stage + ".log")
    report(f"### {stage} / {side} — {config}, {REFS[side]}")
    with log.open("wb") as stream:
        start = time.monotonic()
        run = subprocess.run([*args, "-v", "-Xswiftc", "-stats-output-dir", "-Xswiftc", str(stats)],
                             cwd=source, stdout=stream, stderr=subprocess.STDOUT)
        elapsed = time.monotonic() - start
    report(f"SwiftPM {elapsed:.2f} s, exit {run.returncode}")
    if run.returncode:
        with log.open(errors="replace") as stream:
            errors = [line.strip()[:400] for line in stream if "error:" in line][:10]
        for error in errors:
            print("compiler: " + error)
        run.check_returncode()
    with log.open(errors="replace") as stream:
        flags = driver_flags(stream)
    timers, overlap = phases(set(stats.glob("stats-*.json")) - previous)
    expected = ({APP, CORE, target} if stage == "clean" else {APP} if stage == "ui" else {target})
    report(f"Observed optimization flags: `{flags}`. Approximate Core/Text frontend overlap (s): "
           f"{overlap if overlap is not None else 'n/a'}.")
    for module, values in sorted(timers.items()):
        report(f"{module} leading wall timers (s; not additive): `{dict(list(values.items())[:6])}`")
    validate_flags(flags, expected, config)
    require(expected <= timers.keys(), f"missing project phase statistics: {expected - timers.keys()}")
    binary = (Path(output(*args, "--show-bin-path", cwd=source)) / APP).resolve(strict=True)
    binary.relative_to(scratch.resolve())
    require(binary.is_file() and os.access(binary, os.X_OK), "no linked product in dedicated scratch")
    data = binary.read_bytes()
    require((OLD in data) == (stage == "clean") and (NEW in data) == (stage != "clean"),
            "wrong UI literal in linked product")
    require((BODY_MARK in data) == (config == "debug" and stage in ("body", "api")),
            "wrong implementation marker in linked product")
    if before is not None:
        require(swiftmodule_hash(scratch, target) != before, "public interface edit did not reach compiled module")
    row = dict(commit=REFS[side], stage=stage, side=side, config=config, seconds=round(elapsed, 3),
               bytes=len(data), binary_sha256=sha256(data).hexdigest(), flags=flags,
               phase_wall_seconds=timers, estimated_core_text_overlap_s=overlap)
    Path("report", f"{stage}-{side}.json").write_text(json.dumps(row, indent=2) + "\n")
    return elapsed


def main():
    mode = guard()
    require(mode in MODES and platform.system() == "Darwin" and platform.machine() == "arm64",
            "matched Apple silicon CI only")
    config = "debug" if mode == "warm-debug" else "release"
    jobs = output("sysctl", "-n", "hw.ncpu")
    stages = {"warm-debug": ["clean", "ui", "body", "api"],
              "warm-release": ["clean", "ui", "api"]}.get(mode, ["clean"])
    order = ["pilot", "base"] if mode == "clean" else ["base", "pilot"]
    report(f"## {mode}: SwiftPM only, one runner, no remote cache, signing or package")
    for args in [("xcodebuild", "-version"), ("swift", "--version"),
                 ("xcrun", "--sdk", "macosx", "--show-sdk-build-version"),
                 ("sysctl", "machdep.cpu.brand_string", "hw.ncpu", "hw.memsize")]:
        report(output(*args).replace("\n", "; "))
    Path("report").mkdir()
    Path("report/runner.json").write_text(json.dumps({
        "mode": mode, "commits": REFS, "order": order, "stages": stages, "jobs": int(jobs),
        "xcode": output("xcodebuild", "-version"), "swift": output("swift", "--version"),
        "sdk": output("xcrun", "--sdk", "macosx", "--show-sdk-build-version"),
        "hardware": output("sysctl", "machdep.cpu.brand_string", "hw.ncpu", "hw.memsize"),
    }, indent=2) + "\n")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as temp:
        roots = {side: Path(temp) / str(i) for i, side in enumerate(REFS)}
        for side, folder in roots.items():
            source = folder / "All-of-MacOS"
            subprocess.run(["git", "worktree", "add", "--detach", str(source), REFS[side]], check=True)
            require(output("git", "rev-parse", "HEAD", cwd=source) == REFS[side] and
                    not output("git", "status", "--porcelain", cwd=source), "wrong source checkout")
        for stage in stages:
            results = {side: build(roots[side], side, stage, config, jobs) for side in order}
            report(f"**{stage} pilot/base: {results['pilot'] / results['base']:.4f}** "
                   f"({order[0]} first; one ordered pair, not a release speedup).")
            order.reverse()


if __name__ == "__main__":
    main()
