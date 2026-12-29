"""Compare LLVM's executable lines with git's actual added/modified source lines.

Report-only: only instrumented executable lines have a denominator; list changed
source files for which LLVM emitted no counters. No source or test data in output.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PRODUCT = ("AllOfMacOS", "AOMCore", "AOMMain", "AOMMenuBarNative", "Extensions", "HardwareHelper", "XPC")
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@", re.M)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def source_changes(base):
    if base and not re.fullmatch(r"[0-9a-fA-F]{40}", base):
        raise ValueError("coverage base must be a full commit SHA")
    if not base:
        base = git("merge-base", "origin/main", "HEAD").decode().strip()
        if base == git("rev-parse", "HEAD").decode().strip():
            base = git("rev-parse", "HEAD^").decode().strip()
    base = git("merge-base", base, "HEAD").decode().strip()
    changed = {}
    for raw in git("diff", "--name-only", "--diff-filter=ACMR", "--no-renames", "-z", base, "HEAD", "--", *PRODUCT).split(b"\0"):
        path = raw.decode()
        if Path(path).suffix not in {".swift", ".m", ".mm", ".c", ".cpp", ".h"}:
            continue
        diff = git("diff", "--no-color", "--no-ext-diff", "--no-renames", "-U0", base, "HEAD", "--", path).decode(errors="replace")
        lines = {n for start, length in HUNK.findall(diff)
                 for n in range(int(start), int(start) + (int(length) if length else 1))}
        if lines:
            changed[path] = lines
    return base, changed


def coverage(changes, lcov, root=ROOT):
    mapped, found, hits = set(), set(), set()
    file = None
    for raw in lcov:
        row = raw.rstrip("\r\n")
        if row.startswith("SF:"):
            name = Path(row[3:])
            if name.is_absolute():
                try:
                    name = name.relative_to(root)
                except ValueError:
                    file = None
                    continue
            file = str(name)
        elif row.startswith("DA:") and file in changes:
            line, count, *_ = row[3:].split(",")
            n = int(line)
            mapped.add(file)
            if n in changes[file]:
                found.add((file, n))
                if int(count) > 0:
                    hits.add((file, n))
        elif row == "end_of_record":
            file = None
    return {"changed_source_lines": sum(map(len, changes.values())), "executable_changed_lines": len(found),
            "covered_changed_lines": len(hits), "unmapped_files": sorted(set(changes) - mapped)}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--base", default="")
    ap.add_argument("--output", type=Path, required=True)
    args = ap.parse_args()
    base, changes = source_changes(args.base)
    result = coverage(changes, sys.stdin)
    result.update(base=base, head=git("rev-parse", "HEAD").decode().strip())
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Changed lines {result['covered_changed_lines']}/{result['executable_changed_lines']} instrumented executable lines; "
          f"{len(result['unmapped_files'])} changed sources not instrumented. Base: {base[:12]}. Report only.")


if __name__ == "__main__":
    main()
