#!/usr/bin/env python3
"""7.37: a page benchmark against a baseline measured in the same job, on the
same runner, their runs interleaved (perf-bench.yml `baseline`). Two runs on
shared runners at different hours, or on two runners at once, differ by more
than a change does (two VMs measuring the same build: 14 % apart); runs made
one after the other on one runner see the same machine.

Prints Markdown: per page and switch kind, the baseline's and this build's
median main-thread CPU and busy time and their ratios; the geometric mean of
those ratios; and each run's total CPU against the baseline run made beside
it. Usage: python3 -I scripts/compare-bench.py <baseline folder> <folder>
(each holds summarize-bench.py's summary.json and the bench-<n>.json files)."""
import glob
import json
import math
import os
import re
import statistics
import sys

KINDS = ("first", "rebuilt", "cached")


def geometric_mean(values):
    values = [value for value in values if value > 0]
    return math.exp(sum(math.log(value) for value in values) / len(values)) if values else None


def ratio_text(value):
    return "n/a" if value is None else f"{value:.2f}"


def run_totals(folder):
    """{run number: total main-thread CPU ms} of each readable bench-<n>.json."""
    totals = {}
    for path in glob.glob(os.path.join(folder, "bench-*.json")):
        match = re.search(r"bench-(\d+)\.json$", path)
        if not match:
            continue
        try:
            with open(path) as handle:
                rows = json.load(handle)
            totals[int(match.group(1))] = sum(float(row["cpu_ms"]) for row in rows)
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return totals


def compare(base_folder, folder):
    with open(os.path.join(base_folder, "summary.json")) as handle:
        base = json.load(handle)
    with open(os.path.join(folder, "summary.json")) as handle:
        head = json.load(handle)
    lines = ["## Against the baseline (same runner, runs interleaved)", "",
             "| Page | Switch | n | baseline CPU ms | CPU ms | ratio | baseline busy ms | busy ms | ratio |",
             "|---|---|---|---|---|---|---|---|---|"]
    cpu_ratios, busy_ratios = [], []
    for page in sorted(set(base.get("pages", {})) & set(head.get("pages", {}))):
        for kind in KINDS:
            old, new = base["pages"][page].get(kind), head["pages"][page].get(kind)
            if not old or not new or old["cpu_median"] <= 0 or old["busy_median"] <= 0:
                continue
            cpu = new["cpu_median"] / old["cpu_median"]
            busy = new["busy_median"] / old["busy_median"]
            cpu_ratios.append(cpu)
            busy_ratios.append(busy)
            lines.append(f"| {page} | {kind} | {min(old['n'], new['n'])} | {old['cpu_median']:.1f} | {new['cpu_median']:.1f} | "
                         f"{cpu:.2f} | {old['busy_median']:.1f} | {new['busy_median']:.1f} | {busy:.2f} |")
    result = {"cells": len(cpu_ratios), "cpu_ratio": geometric_mean(cpu_ratios), "busy_ratio": geometric_mean(busy_ratios)}
    lines += ["", f"Geometric mean over {result['cells']} page/switch cells: CPU {ratio_text(result['cpu_ratio'])}, "
                  f"busy {ratio_text(result['busy_ratio'])}."]

    old_runs, new_runs = run_totals(base_folder), run_totals(folder)
    pairs = [(number, new_runs[number] / old_runs[number]) for number in sorted(set(old_runs) & set(new_runs)) if old_runs[number] > 0]
    result["run_cpu_ratios"] = [ratio for _, ratio in pairs]
    result["run_cpu_ratio"] = statistics.median(result["run_cpu_ratios"]) if pairs else None
    if pairs:
        lines.append("Each run's total main-thread CPU against the baseline run beside it: "
                     + ", ".join(f"run {number} {ratio:.2f}" for number, ratio in pairs)
                     + f" (median {result['run_cpu_ratio']:.2f}).")

    for key, field, label, unit in (("reopen", "cpu_median", "Window reopen CPU median", "ms"),
                                    ("idle", "cpu_median", "Idle CPU median", "%"),
                                    ("idle", "rss_mb_max", "Idle memory max", "MB")):
        old, new = (base.get(key) or {}).get(field), (head.get(key) or {}).get(field)
        if old is not None and new is not None:
            lines.append(f"{label}: baseline {old:.1f} {unit}, this build {new:.1f} {unit}.")
    return result, lines


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        _, lines = compare(argv[1], argv[2])
    except (OSError, ValueError, KeyError) as error:
        print(f"Cannot compare: {error}", file=sys.stderr)
        return 1
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
