#!/usr/bin/env python3
"""One cold, unsigned 7.51 test. Never publish verbose output, raw stats or paths."""
from collections import Counter
from hashlib import sha256
import json
import math
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys
import tempfile
import time

SOURCE = "621f358e8df22a178097ed222d8fd9ece73607a6"
TREE = "4fb6c8eca39faf54777997c21df7021177ab45e1"
BRANCH = "refs/heads/experiment/dot-751-variant-proof-preserve-1213"
APP = "AllOfMacOS"
ENTRY = "AllOfMacOS/App/AllOfMacOSApp.swift"
INPUTS = "313e8ee76d1857fba91ddbf603189a234773f56b6d5c21005b3acbdb1d6718ec"
IMPORTS = "ed9bb13969cc5a1528183db499cda9a84f80065ded6026cbedb2970d24d73d3d"
# 621f358e, CI job 150655118179, quoted XCTest identities sorted, LF joined.
TESTS = "5d684df2dba74ee0ce0be959d537ab378dff4e2b18182f6c2e733361e76e1e9e"
SKIPS = "17ab8b2b4e3d4ddd9e994ba94d441e2017714d1cdf8d40a446547caa1aa1eea8"
WRAPPER = re.compile(r"(?:^|\s)(builtin-SwiftDriver|builtin-Swift-Compilation(?:-Requirements)?)\s+--\s+")
ANSI = re.compile(r"\x1b\[[0-9;]*m")
LIMIT = 2 * 1024 * 1024
ARCHIVE_CASE = "'-[AllOfMacOSTests.AOM7292Tests testProtectedArchivesAndTheirFilesAreTheOwnersAlone]'"


class EvidenceError(Exception):
    """Only fixed reason codes, never exception text from the compiler or OS."""


def check(value, code):
    if not value:
        raise EvidenceError(code)


def run(*args):
    return subprocess.check_output(args, stderr=subprocess.DEVNULL, text=True).strip()


def digest(values):
    return sha256("\n".join(sorted(values)).encode()).hexdigest()


def sources(root):
    paths = run("git", "ls-files", "--", "AllOfMacOS/*.swift").splitlines()
    imports = run("git", "grep", "-l", "@testable import AllOfMacOS", "--", "AllOfMacOSTests").splitlines()
    check(len(paths) == 572 and digest(paths) == INPUTS and ENTRY in paths, "source-manifest")
    check(len(imports) == 141 and digest(imports) == IMPORTS, "testable-imports")
    return {str(root / p): p for p in paths}


def option(args, flag, default=None):
    values = [args[i+1] for i, x in enumerate(args[:-1]) if x == flag]
    values += [x[len(flag)+1:] for x in args if x.startswith(flag + "=")]
    check(len(set(values)) <= 1 and args[-1] != flag, "ambiguous-driver-option")
    return values[0] if values else default


def driver(line):
    # One underlying plan can be echoed in a driver, requirements and compilation
    # task. Group by output map, never by the number of matching text lines.
    if "-output-file-map" not in line or "-module-name" not in line:
        return None
    found = WRAPPER.search(line)
    if found:
        if re.search(r"\b(?:warning|error|note):", line[:found.start()]):
            return None
        stage, command = found[1], line[found.end():]
    elif re.match(r"^(?:\S*/)?swiftc\s", line.strip()):
        stage, command = "swiftc", line.strip()
    else:
        return None
    args = shlex.split(command)
    if not args or Path(args[0]).name != "swiftc" or option(args, "-module-name") != APP:
        return None
    args = [a for a in args if a != "-Xfrontend"]
    output = option(args, "-output-file-map")
    lists = {a[1:] for a in args if a.startswith("@") and a.endswith(".SwiftFileList")}
    if option(args, "-filelist"):
        lists.add(option(args, "-filelist"))
    check(output and len(lists) == 1, "unsupported-driver-inputs")
    symbol = option(args, "-entry-point-function-name")
    check(symbol in (None, "AllOfMacOS_main"), "unknown-entry-point")
    check(set(args) & {"-O", "-Osize", "-Ounchecked", "-Onone"} == {"-Onone"}, "not-debug")
    target = option(args, "-target", "")
    check(re.fullmatch(r"arm64-apple-macosx?14(?:\.0){0,2}", target), "wrong-target")
    check(option(args, "-swift-version") == "5", "unexpected-language")
    flags = dict(module=APP, platform=target, language="5", optimization="-Onone",
                 entry=symbol or "main", testability="-enable-testing" in args,
                 parse_as_library="-parse-as-library" in args,
                 batch="-enable-batch-mode" in args, incremental="-incremental" in args,
                 wmo=bool({"-wmo", "-whole-module-optimization"} & set(args)))
    return stage, Path(output), Path(lists.pop()), flags


class Trace:
    def __init__(self):
        self.plans, self.active, self.outcomes, self.totals = {}, set(), {}, None
        self.total = 0
        self.row_errors = Counter()
        self.failure_rows = self.assertion_rows = 0

    def consume(self, raw):
        self.total += len(raw)
        check(len(raw) < LIMIT and self.total <= 128 * 1024 * 1024, "verbose-bound")
        line = ANSI.sub("", raw.decode("utf-8", "replace"))
        receipt = driver(line)
        if receipt:
            stage, path, inputs, flags = receipt
            plan = self.plans.setdefault(path, (inputs, flags, Counter()))
            check(len(self.plans) <= 2 and plan[:2] == (inputs, flags), "conflicting-driver-plans")
            plan[2][stage] += 1
        m = re.match(r"^\s*Test Case ('[^'\n]+') (started|passed|skipped|failed)\b", line)
        if m:
            name, state = m.groups()
            if state == "started":
                if name in self.active or name in self.outcomes:
                    self.row_errors["repeated-start"] += 1
                else:
                    self.active.add(name)
            else:
                self.failure_rows += int(state == "failed")
                if name not in self.active:
                    self.row_errors["terminal-without-start"] += 1
                else:
                    self.active.remove(name)
                    self.outcomes[name] = state
        elif re.match(r"^\s*Test Case\b", line):
            self.row_errors["malformed-case-row"] += 1
        # Keep no assertion details, test names, paths or arbitrary text in the report.
        if re.search(r": error: .*? : (?:XCTAssert\w* failed\b|failed - )", line):
            self.assertion_rows += 1
        summary = re.search(r"Executed (\d+) tests, with (\d+) tests skipped and (\d+) failures?", line)
        if summary:
            self.totals = tuple(map(int, summary.groups()))

    def diagnostic(self, status):
        return dict(swift_test_exit=status, finished_cases=len(self.outcomes),
                    unfinished_cases=len(self.active), row_errors=dict(self.row_errors),
                    failed_rows=self.failure_rows, assertion_rows=self.assertion_rows,
                    archive_mode_case=self.outcomes.get(ARCHIVE_CASE, "not-observed"))

    def tests(self):
        check(not self.row_errors, "xctest-row-format")
        check(not self.failure_rows and not self.assertion_rows, "xctest-failed")
        skips = [k for k, state in self.outcomes.items() if state == "skipped"]
        check(not self.active and self.totals == (1421, 17, 0), "suite-incomplete")
        check(digest(self.outcomes) == TESTS and digest(skips) == SKIPS, "suite-identities")
        return dict(count=1421, passed=1404, skipped=17, test_names_sha256=TESTS,
                    skip_names_sha256=SKIPS, testable_import_files=141)


def unique(pairs):
    result = dict(pairs)
    check(len(result) == len(pairs), "duplicate-json-field")
    return result


def file_info(path, start, end):
    s = path.lstat()
    check(stat.S_ISREG(s.st_mode) and s.st_size > 0 and s.st_nlink == 1, "unsafe-output")
    check(start <= s.st_mtime_ns <= end, "stale-output")
    return s


def read_json(path, start, end):
    check(file_info(path, start, end).st_size <= 16 * 1024 * 1024, "metadata-size")
    return json.loads(path.read_bytes(), object_pairs_hook=unique)


def macho(path, start, end, kind=1):
    s = file_info(path, start, end)
    with path.open("rb") as f:
        h = f.read(32)
        # MH_MAGIC_64 / CPU_TYPE_ARM64 / MH_OBJECT, MH_EXECUTE or MH_BUNDLE.
        check(len(h) == 32 and h[:8] == bytes.fromhex("cffaedfe0c000001")
              and int.from_bytes(h[12:16], "little") == kind, "not-arm64-mach-o")
        value = sha256(h)
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            value.update(chunk)
    return (s.st_dev, s.st_ino), value.hexdigest(), s.st_size


def symbols(path):
    raw = run("xcrun", "nm", str(path))
    return set(re.findall(r"(?m)^\s*[0-9a-fA-F]+\s+[Tt]\s+_(main|AllOfMacOS_main)\s*$", raw))


def variants(trace, inputs, scratch, start, end, inspect_entry=symbols):
    check(len(trace.plans) == 2, "need-two-driver-plans")
    debug = scratch / "out/Intermediates.noindex/AllOfMacOS.build/Debug"
    details, hashes, used = {}, {}, set()
    for path, (listing, flags, stages) in trace.plans.items():
        role = "testable" if flags["entry"] != "main" else "product"
        check(role not in details, "duplicate-entry-role")
        folder = path.parent
        check(folder.resolve() == folder and folder.parent.parent.parent == debug
              and folder.parent.name == "Objects-normal" and folder.name == "arm64"
              and folder.parent.parent.name.endswith(".build"), "unrecognized-build-layout")
        # SwiftPM 6.4 gives the linked executable module a distinct TARGET_NAME:
        # <name>-<signed hex hash>-testable. Swift Build names the map using
        # TARGET_NAME, *not* the shared -module-name. Never publish this hash.
        prefix = path.name.removesuffix("-OutputFileMap.json")
        allowed = APP if role == "product" else APP + r"(?:--?[0-9A-Fa-f]{1,16}-testable)?"
        check(re.fullmatch(allowed, prefix) and path.name == prefix + "-OutputFileMap.json"
              and listing.parent == folder and listing.name in {prefix + ".SwiftFileList", APP + ".SwiftFileList"},
              "driver-metadata-path")
        check(file_info(listing, start, end).st_size < LIMIT, "filelist-size")
        names = []
        for line in listing.read_text().splitlines():
            fields = shlex.split(line)
            check(len(fields) == 1, "filelist-line")
            names.append(fields[0])
        check(len(names) == len(inputs) and set(names) == set(inputs), "filelist-source-drift")
        data = read_json(path, start, end)
        check(isinstance(data, dict) and set(data) == set(inputs) | {""}, "map-source-drift")
        receipts, size = {}, 0
        for name, relative in inputs.items():
            dest = Path(data[name]["object"])
            check(dest.parent == folder and dest.suffix == ".o", "foreign-object")
            ident, value, length = macho(dest, start, end)
            check(ident not in used, "reused-object")
            used.add(ident)
            receipts[relative] = value
            size += length
            if relative == ENTRY:
                check(inspect_entry(dest) == {flags["entry"]}, "entry-symbol-mismatch")
        hashes[role] = receipts
        details[role] = dict(driver=flags, wrapper_lines=dict(stages), target_suffix=prefix != APP,
                             map_id=sha256(str(path.relative_to(debug)).encode()).hexdigest(),
                             map_sha256=sha256(path.read_bytes()).hexdigest(),
                             input_count=len(names), sources_sha256=digest(inputs.values()),
                             object_count=len(receipts), object_bytes=size,
                             object_set_sha256=digest(k + ":" + v for k, v in receipts.items()),
                             entry_object_sha256=receipts[ENTRY], entry_symbol_verified=True)
    a, b = hashes["product"], hashes["testable"]
    check(a[ENTRY] != b[ENTRY], "entry-objects-identical")
    return dict(variants=details, distinct_driver_maps=len(details), distinct_objects=len(used),
                identical_object_bytes_by_source=sum(a[k] == b[k] for k in a),
                tracked_flag_differences=sorted(k for k, v in details["product"]["driver"].items()
                                             if details["testable"]["driver"][k] != v))


def frontend(stats, start, end):
    # Both variants report the SAME module name. No per-variant attribution
    # from timestamps, no summing overlapping wall timers as elapsed time.
    rows, irgen = [], []
    for path in stats.glob("stats-*-swift-frontend-AllOfMacOS-*.json"):
        values = read_json(path, start, end)
        clocks = [v for k, v in values.items()
                  if k.startswith("time.swift-frontend.AllOfMacOS-") and k.endswith(".wall")]
        check(len(clocks) == 1, "ambiguous-frontend-clock")
        for x in clocks + [values.get("time.swift.IRGen.wall", 0)]:
            check(type(x) in (float, int) and math.isfinite(x) and x >= 0, "bad-timer")
        rows.extend(clocks)
        irgen.append(values.get("time.swift.IRGen.wall", 0))
    check(len(rows) >= 2 and sum(rows) > 0 and sum(irgen) > 0, "unsupported-frontend-stats")
    return dict(module=APP, reports=len(rows), reports_with_irgen=sum(x > 0 for x in irgen),
                frontend_wall_sum_s=round(sum(rows), 3), irgen_wall_sum_s=round(sum(irgen), 3),
                per_variant_attribution=False, additive_elapsed=False)


def test_once(jobs, stats):
    trace = Trace()
    cmd = ["swift", "test", "-c", "debug", "-j", str(jobs), "-v",
           "-Xswiftc", "-stats-output-dir", "-Xswiftc", str(stats)]
    with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT) as child:
        try:
            while raw := child.stdout.readline(LIMIT):
                trace.consume(raw)
            status = child.wait()
        finally:
            if child.poll() is None:
                child.kill()
    return trace, status


def private_output(path):
    return os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)


def check_runner_modes(stats):
    # Probe the normal mode *without setting or reading the process umask*.
    # O_CREAT(0644) is an actual expectation of AOM7292Tests. Fail before
    # compiling if the existing environment is incompatible; never relax it.
    check(stat.S_IMODE(stats.lstat().st_mode) == 0o700, "private-directory-required")
    sample = stats / "mode-preflight"
    fd = os.open(sample, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
    try:
        check(stat.S_IMODE(os.fstat(fd).st_mode) == 0o644, "incompatible-runner-modes")
    finally:
        os.close(fd)
        sample.unlink()


def protect_stats(stats):
    # Children run unchanged. Their temporary files are inaccessible outside
    # this private directory and are removed when the context closes.
    for path in stats.iterdir():
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            meta = os.fstat(fd)
            check(stat.S_ISREG(meta.st_mode) and meta.st_nlink == 1, "unsafe-stat-file")
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)


def suite_result(result, trace, status):
    result["suite_equivalent"] = False
    result["suite_diagnostic"] = trace.diagnostic(status)
    try:
        tests = trace.tests()
        check(status == 0, "swift-test-failed")
    except EvidenceError as error:
        result["suite_reason"] = str(error)
    else:
        result["tests"] = tests
        result["suite_equivalent"] = True


def measure(result):
    env = os.environ
    check(env.get("GITHUB_ACTIONS") == "true" and env.get("GITHUB_EVENT_NAME") == "push"
          and env.get("GITHUB_REPOSITORY") == "kyw1-2/All-of-MacOS"
          and env.get("GITHUB_RUN_ATTEMPT") == "1" and env.get("GITHUB_REF") == BRANCH,
          "not-an-opt-in-run")
    result["stage"] = "source"
    root = Path.cwd().resolve()
    scratch = root / ".build"
    check(run("git", "rev-parse", "HEAD") == SOURCE and run("git", "rev-parse", "HEAD^{tree}") == TREE
          and not os.path.lexists(scratch) and not run("git", "status", "--porcelain"), "not-cold-pinned-tree")
    inputs = sources(root)
    result["stage"] = "toolchain"
    swift = "Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)"
    check(run("swift", "--version").splitlines()[0] == swift
          and run("xcodebuild", "-version").splitlines() == ["Xcode 27.1", "Build version 27A9275"]
          and run("xcrun", "--sdk", "macosx", "--show-sdk-build-version") == "26A425"
          and run("uname", "-m") == "arm64", "unsupported-toolchain")
    jobs = int(run("sysctl", "-n", "hw.ncpu"))
    check(jobs == 3, "different-runner")
    result.update(source=SOURCE, tree=TREE, swift=swift, xcode="27.1 (27A9275)",
                  macos_sdk="26A425", arch="arm64", jobs=jobs, stage="test")
    with tempfile.TemporaryDirectory(dir=env["RUNNER_TEMP"]) as tmp:
        stats = Path(tmp)
        result["stage"] = "file-mode-preflight"
        check_runner_modes(stats)
        result["stage"] = "test"
        start = time.time_ns()
        launched = time.monotonic()
        trace, status = test_once(jobs, stats)
        end = time.time_ns()
        result["swift_test_seconds"] = round(time.monotonic() - launched, 3)
        result["driver_maps_seen"] = len(trace.plans)
        result["stage"] = "suite-identities"
        suite_result(result, trace, status)
        result["stage"] = "protect-stats"
        protect_stats(stats)
        result["stage"] = "driver-and-outputs"
        result["outputs"] = variants(trace, inputs, scratch, start, end)
        result["stage"] = "frontend-timers"
        result["frontend"] = frontend(stats, start, end)
        result["stage"] = "linked-products"
        products = scratch / "out/Products/Debug"
        result["executable_sha256"] = macho(products / APP, start, end, 2)[1]
        bundles = list(products.glob("*.xctest/Contents/MacOS/*"))
        check(len(bundles) == 1, "missing-or-ambiguous-test-host")
        result["xctest_sha256"] = macho(bundles[0], start, end, 8)[1]
        check(not run("git", "status", "--porcelain", "--untracked-files=no"), "source-changed")
        result["stage"] = "suite-identities"
        if not result["suite_equivalent"]:
            raise EvidenceError(result["suite_reason"])


def main():
    result = dict(verified=False, scope="Debug only; not a Release comparison or a saving estimate")
    try:
        measure(result)
        check(result.get("suite_equivalent") is True, "unverified-suite")
        result.update(verified=True, stage="complete")
    except EvidenceError as error:
        result["reason"] = str(error)
    except Exception:
        result["reason"] = "unsupported-receipt-or-tool-error"
    output = json.dumps(result, indent=2, sort_keys=True, allow_nan=False)
    check(len(output) <= 16384, "summary-too-large")
    dest = Path(os.environ["RUNNER_TEMP"]) / "aom-751-variant-summary.json"
    with os.fdopen(private_output(dest), "w") as f:
        f.write(output + "\n")
    print(output)
    return 0 if result["verified"] else 1


if __name__ == "__main__":
    sys.exit(main())
