#!/usr/bin/env python3
"""Ratchet production Swift warnings in the actual release compile log.

A warning's allowance belongs to its source path, message and number of sites.
Line numbers are used only within one build to deduplicate batch compiler output;
inserting a line in an otherwise unchanged file must not break a PR. A warm
compile checks the warnings it emitted; only a clean build can measure all debt.
"""
import argparse
import collections
import json
import re
import sys
from pathlib import Path

DEFAULT_BASELINE = Path(__file__).resolve().parent / "baselines/swift-release-warnings.json"
# Parse compiler diagnostics, not grep'd source lines or quoted build commands.
# Handle both raw swift output and timestamps/job names from gh run view --log.
ROOTS = r"AOMCore|AllOfMacOS|AOMMenuBarNative|AOMMain|Extensions|HardwareHelper|XPC"
LOCATION = re.compile(r"(?:^|[/\s])(?P<file>(?:" + ROOTS + r")/[^:\n]+?\.swift):"
                      r"(?P<line>[0-9]+):(?P<col>[0-9]+): warning: (?P<message>.+)")
ESCAPE = re.compile(r"\x1b\][^\x1b\x07]*(?:\x1b\\|\x07)|\x1b\[[0-?]*[ -/]*[@-~]")
TAG = re.compile(r"\s+\[#[^]]+\]$")
TIMING = re.compile(r"\btook [0-9]+(?:\.[0-9]+)?ms to type-check\b")


def warnings(lines):
    locations = set()
    for raw in lines:
        match = LOCATION.search(ESCAPE.sub("", raw.rstrip()))
        if match:
            message = TAG.sub("", match["message"])
            if not TIMING.search(message):
                locations.add((match["file"], message, int(match["line"]), int(match["col"])))
    return collections.Counter((file, msg) for file, msg, _, _ in locations)


def entries(counts):
    return [{"file": file, "message": msg, "sites": count} for (file, msg), count in sorted(counts.items())]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("check", "record", "report"))
    parser.add_argument("log", help="Compiler log, or - for stdin")
    parser.add_argument("--baseline", type=Path, default=DEFAULT_BASELINE)
    parser.add_argument("--commit", default="", help="Full SHA of a reviewed clean release, for record")
    parser.add_argument("--run", default="", help="CI run URL for record")
    args = parser.parse_args()
    if args.log == "-":
        current = warnings(sys.stdin)
    else:
        with open(args.log, encoding="utf-8", errors="replace") as source:
            current = warnings(source)
    if args.mode == "record":
        if not re.fullmatch(r"[0-9a-f]{40}", args.commit) or not args.run.startswith(
            "https://github.com/kyw1-2/All-of-MacOS/actions/runs/"
        ):
            parser.error("record requires the commit and CI run of a clean build")
        print(json.dumps({"commit": args.commit, "run": args.run, "warnings": entries(current)}, ensure_ascii=False, indent=2))
        return 0
    if args.mode == "report":
        print(json.dumps({"observed_sites": sum(current.values()), "warnings": entries(current)}, ensure_ascii=False, indent=2))
        return 0
    baseline = json.loads(args.baseline.read_text(encoding="utf-8"))
    allowed = collections.Counter({(entry["file"], entry["message"]): entry["sites"] for entry in baseline["warnings"]})
    print(f"Production Swift warning sites emitted: {sum(current.values())}; allowed across a clean release: {sum(allowed.values())}")
    for (file, message), count in sorted((current - allowed).items()):
        print(f"New (+{count}) {file}: {message}")
    return int(bool(current - allowed))


if __name__ == "__main__":
    sys.exit(main())
