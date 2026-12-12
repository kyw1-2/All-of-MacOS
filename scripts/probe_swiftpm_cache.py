"""CI-only SE-0547 capability check and optional, unsigned same-runner comparison."""

import hashlib
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import tempfile
from time import monotonic

BRANCH = "experiment/dot-749-native-cache-1212"
TITLE = b"Totals and Most-Used Inputs"
MARK = b"AOM749_TIMING_EDITED_38C2E1"
FLAGS = ("--enable-build-caching", "--disable-build-caching", "--build-cache-path",
         "--build-cache-size-limit", "--enable-build-cache-diagnostic-remarks",
         "--enable-build-cache-prefix-mapping", "--trace-events-file")


def report(line):
    print(line, flush=True)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
        print(line + "  ", file=stream)


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def output(*cmd, cwd=None):
    return subprocess.check_output(cmd, text=True, cwd=cwd, stderr=subprocess.STDOUT).strip()


def capability(*cmd, cwd=None):
    result = subprocess.run(cmd, text=True, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return result.stdout if result.returncode == 0 else ""


def new_config(work):
    # No inherited shared or project cache settings, even during help queries
    # and --show-bin-path lookups. mkdir() rejects a preexisting path.
    require(not os.path.lexists(work / ".swiftpm"), "unexpected package configuration")
    (work.parent / "swiftpm-config").mkdir(mode=0o700)


def spm_command(work, command, *args):
    return ["swift", command, "--config-path", str(work.parent / "swiftpm-config"), *args]


def check_config(work, cas, cached):
    # get-configuration hides remote/plugin settings if caching is disabled.
    # Require an exact enabled allowlist before any compiler can use this CAS.
    lines = output(*spm_command(work, "package", "build-cache", "get-configuration"), cwd=work).splitlines()
    expected = ["build cache: enabled", f"path: {cas}", "size limit: 2G",
                "diagnostic remarks: enabled", "prefix mapping: enabled"]
    require(lines == (expected if cached else ["build cache: disabled"]),
            "unknown, nonlocal or unexpected SwiftPM cache configuration")


def eligible(work):
    work.mkdir(parents=True)
    new_config(work)
    swift = next((line for line in output("swift", "--version").splitlines()
                  if "Swift version" in line), "unknown Swift version")
    version = capability(*spm_command(work, "package", "--version"), cwd=work)
    spm = next((line for line in version.splitlines() if "Package Manager" in line), "unknown SwiftPM version")
    report(f"### {swift}; {spm}")
    public = capability(*spm_command(work, "build", "--help"), cwd=work)
    hidden = capability(*spm_command(work, "build", "--help-hidden"), cwd=work)
    frontend = capability("swiftc", "-help-hidden")
    visible = set(re.findall(r"--[\w-]+", public))
    missing = [flag for flag in FLAGS if flag not in visible]
    experimental = sorted(set(re.findall(r"--[\w-]*experimental[\w-]*build-cach[\w-]*", hidden)))
    report("Missing public build options: " + (", ".join(missing) or "none"))
    report("Experimental cache options: " + ((", ".join(experimental) or "none") if hidden else "unknown"))
    support = "-cache-compile-job" in frontend if frontend else "unknown"
    report(f"Compiler advertises -cache-compile-job: {support}. "
           "Neither compiler support nor private options establish SwiftPM support.")
    package_api = "get-configuration" in capability(*spm_command(work, "package", "build-cache", "--help"), cwd=work)
    report(f"Public swift package build-cache API: {package_api}")
    reasons = []
    for name, value in (("Swift", swift), ("SwiftPM", spm)):
        match = re.search(r"\b(\d+)\.(\d+)", value)
        if not match or tuple(map(int, match.groups())) < (6, 5):
            reasons.append(f"{name} below 6.5 or unrecognized")
        if re.search(r"snapshot|development|\bdev\b|beta|preview|trunk", value, re.I):
            reasons.append(f"{name} not a stable toolchain")
    if missing or not package_api:
        reasons.append("public SE-0547 command surface incomplete")
    if reasons:
        report("**SKIP: " + "; ".join(reasons) + ".** Zero package builds. No AOM timing claim.")
        return False
    return True


def evidence(trace, log, cas, module):
    """Require Swift target evidence, not a hit on an SDK import or manifest."""
    tasks = json.loads(trace.read_bytes())
    keys, descriptions = set(), set()
    for event in tasks:
        args = event.get("args", {})
        command = args.get("commandLine", "")
        for item in args.get("cacheKeys", []):
            options = item.get("casOptions", {})
            require(not options.get("remoteServicePath"), "unexpected remote service")
            if not (item.get("source", "").lower() == "swift"
                    and re.search(r"-module-name\s+" + re.escape(module) + r"\b", command)
                    and re.search(r"(?<!\S)-(?:c|emit-object)(?!\S)", command)):
                continue
            path = Path(options.get("casPath", "")).resolve()
            require(path == cas or cas in path.parents, "Swift task did not use private local CAS")
            if item.get("cacheKey"):
                keys.add(item["cacheKey"])
                descriptions.add(args["description"])

    # In verbose output SwiftPM groups a task's command and remarks after its
    # execution description. Never credit an arbitrary neighboring cache hit.
    boundaries = {e["args"]["description"] for e in tasks if e.get("args", {}).get("description")}
    target = False
    hits = misses = target_hits = 0
    with log.open(errors="replace") as lines:
        for line in lines:
            line = line.strip()
            if line in boundaries:
                target = line in descriptions
            match = re.fullmatch(r"(?:(?:info|remark|note):\s*)?(?:replay )?cache (hit|miss)", line, re.I)
            if not match:
                continue
            if match[1].lower() == "hit":
                hits += 1
                target_hits += int(target)
            else:
                misses += 1
    report(f"Diagnostic hit/miss lines: {hits}/{misses}; {module} Swift compile keys: "
           f"{len(keys)}; target replay lines: {target_hits} (not a task hit rate).")
    return keys, target_hits


def size(path):
    return int(output("du", "-sk", str(path)).split()[0]) / 1024


def build(work, product, module, cas, label, cached, edited):
    """Fresh scratch for every trial. Only the private local compiler CAS survives."""
    root = cas.parent
    trace, log = root / (label + ".json"), root / (label + ".log")
    with tempfile.TemporaryDirectory(dir=root, prefix="scratch-") as scratch:
        check_config(work, cas, cached)
        args = spm_command(work, "build", "-c", "release", "--scratch-path", scratch,
                   "-j", output("sysctl", "-n", "hw.ncpu"))
        if cached:
            args += ["--enable-build-caching", "--build-cache-path", str(cas),
                     "--build-cache-size-limit", "2G", "--enable-build-cache-prefix-mapping",
                     "--enable-build-cache-diagnostic-remarks"]
        else:
            args += ["--disable-build-caching"]
        before = size(cas)
        io = resource.getrusage(resource.RUSAGE_CHILDREN)
        start = monotonic()
        with log.open("wb") as stream:
            result = subprocess.run([*args, "--verbose", "--trace-events-file", str(trace)],
                                    cwd=work, stdout=stream, stderr=subprocess.STDOUT)
        seconds = monotonic() - start
        end = resource.getrusage(resource.RUSAGE_CHILDREN)
        after = size(cas)
        report(f"**{label}** {seconds:.2f}s, exit {result.returncode}; CAS {before:.1f} → {after:.1f} MiB, "
               f"scratch {size(scratch):.1f} MiB; child block I/O in/out: "
               f"{end.ru_inblock - io.ru_inblock}/{end.ru_oublock - io.ru_oublock} "
               "(zero can mean unreported).")
        if result.returncode:
            with log.open(errors="replace") as stream:
                errors = [line.strip()[:250] for line in stream if "error:" in line]
            print("\n".join("Compiler: " + line for line in errors[:4]))
            result.check_returncode()
        check_config(work, cas, cached)
        binary = (Path(output(*args, "--show-bin-path", cwd=work)) / product).resolve(strict=True)
        require(Path(scratch).resolve() in binary.parents and os.access(binary, os.X_OK),
                "product outside fresh scratch or not executable")
        data = binary.read_bytes()
        expected, stale = (MARK, TITLE) if edited else (TITLE, MARK)
        require(expected in data and stale not in data, "stale or missing output marker")
        if product == "CacheCanary":
            require(output(str(binary), cwd=work) == "anchor:" + expected.decode(), "unexpected canary")
        report(f"Verified {'edited' if edited else 'seed'} literal, binary SHA256 {hashlib.sha256(data).hexdigest()}")
        if not cached:
            require(not any(e.get("args", {}).get("cacheKeys") for e in json.loads(trace.read_bytes())),
                    "uncached control unexpectedly reported compiler cache keys")
            return seconds, set(), 0
        require(after > 0, "empty compiler cache despite enable flag")
        keys, hits = evidence(trace, log, cas, module)
        return seconds, keys, hits


def fixture(work):
    (work / "Sources/CacheAnchor").mkdir(parents=True)
    (work / "Sources/CacheCanary").mkdir()
    (work / "Package.swift").write_text("""// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "CacheCanary", platforms: [.macOS(.v14)], targets: [
    .target(name: "CacheAnchor"),
    .executableTarget(name: "CacheCanary", dependencies: ["CacheAnchor"])
])
""")
    (work / "Sources/CacheAnchor/CacheAnchor.swift").write_text('public func anchor() -> String { "anchor:" }\n')
    source = work / "Sources/CacheCanary/main.swift"
    source.write_bytes(b'import CacheAnchor\nprint(anchor() + "' + TITLE + b'")\n')
    return source


def experiment(root, canary):
    root.mkdir()
    work, cas = root / "project", root / "cas"
    cas.mkdir(mode=0o700)
    if canary:
        source = fixture(work)
        product, module = "CacheCanary", "CacheAnchor"
    else:
        require(shutil.disk_usage(root).free > 6 * 1024**3, "insufficient free space for Release experiment")
        work.mkdir()
        shutil.copy2("Package.swift", work)
        for folder in ("AllOfMacOS", "AOMCore", "AOMMenuBarNative", "AllOfMacOSTests"):
            shutil.copytree(folder, work / folder)
        source = work / "AllOfMacOS/Views/StatisticsView.swift"
        product, module = "AllOfMacOS", "AOMCore"
    report(f"### {product}: Release, fresh scratch, one process at a time")
    new_config(work)
    configure = spm_command(work, "package", "build-cache", "configure")
    output(*configure, "--enable-caching", "--path", str(cas), "--size-limit", "2G",
           "--enable-diagnostic-remarks", "--enable-prefix-mapping", cwd=work)
    original, stamp = source.read_bytes(), source.stat().st_mtime_ns
    require(original.count(TITLE) == 1 and MARK not in original and len(TITLE) == len(MARK), "bad edit fixture")
    args = work, product, module, cas
    seed, old_keys, _ = build(*args, "seed", True, False)
    require(old_keys, f"no attributed local {module} Swift compile key; cannot establish reuse")
    source.write_bytes(original.replace(TITLE, MARK))
    os.utime(source, ns=(stamp, stamp))
    require(source.stat().st_mtime_ns == stamp, "fixture mtime drift")
    edited = hashlib.sha256(source.read_bytes()).digest()
    warm, new_keys, hits = build(*args, "edited-cached", True, True)
    require(edited == hashlib.sha256(source.read_bytes()).digest(), "source changed after cached trial")
    output(*configure, "--disable-caching", cwd=work)
    cold, _, _ = build(*args, "edited-uncached", False, True)
    require(edited == hashlib.sha256(source.read_bytes()).digest(), "source changed after uncached trial")
    require(old_keys.intersection(new_keys) and hits, f"no verified unchanged {module} compiler replay")
    if not canary:
        report(f"Same edited input, warm/off wall ratio: {warm / cold:.3f}; "
               f"seed + warm total: {seed + warm:.2f}s. CAS I/O and pruning included in SwiftPM wall time. "
               "Single ordered pair, no cross-runner, signing, packaging or release speed claim.")


def main():
    branch = os.environ.get("GITHUB_REF_NAME")
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_OS") == "macOS"
            and os.environ.get("GITHUB_REPOSITORY") == "kyw1-2/All-of-MacOS"
            and branch in (BRANCH, BRANCH + "-pair"), "not an authorized experiment job")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"], prefix="aom-swiftpm-") as tmp:
        root = Path(tmp).resolve()
        if not eligible(root / "eligibility" / "project"):
            return
        require(not any(k.startswith("COMPILATION_CACHE_") or k == "XCODE_XCCONFIG_FILE"
                        for k in os.environ), "unexpected compiler cache or Xcode overrides")
        experiment(root / "canary", True)
        report("**Canary passed:** local Swift replay and equal-length backdated edit verified.")
        if branch == BRANCH + "-pair":
            experiment(root / "aom", False)
        else:
            report("Probe only: no AOM build requested.")


if __name__ == "__main__":
    main()
