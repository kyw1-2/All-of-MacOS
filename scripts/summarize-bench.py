#!/usr/bin/env python3
"""7.35 (P1-12): sums up AOM's page benchmark runs (--aom-preview-bench).

  summarize-bench.py OUT.md OUT.json RUNNER_LABEL bench-*.json [--reopen reopen-*.json] [--idle idle.txt]

Per page: first visits (the page is built) and revisits (shown again), each
with the median and the 90th percentile of the main thread's busy time and
CPU time, and the number of samples. Reopen runs: median CPU and worst stall.
Idle: the preview app's CPU and memory while nothing happens. Thresholds are
not set here; they come from the spread these runs show.
"""
import json
import statistics
import sys


def p90(values):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(round(0.9 * (len(ordered) - 1))))]


def main(argv):
    out_md, out_json, runner = argv[1], argv[2], argv[3]
    rest = argv[4:]
    groups, current = {"bench": [], "reopen": [], "idle": []}, "bench"
    for item in rest:
        if item in ("--reopen", "--idle"):
            current = item[2:]
            continue
        groups[current].append(item)
    switches = []
    for path in groups["bench"]:
        try:
            switches += json.load(open(path))
        except (OSError, ValueError):
            print(f"unreadable: {path}", file=sys.stderr)
    pages = {}
    for row in switches:
        if "page" not in row or "ms" not in row:
            continue
        kind = "first" if row.get("first") else "again"
        pages.setdefault(row["page"], {"first": [], "again": []})[kind].append(row)
    summary = {"runner": runner, "files": len(groups["bench"]), "pages": {}}
    lines = [f"## Page switches ({runner}, {len(groups['bench'])} runs)", "",
             "| Page | Visit | n | busy ms median | busy ms p90 | CPU ms median | CPU ms p90 |", "|---|---|---|---|---|---|---|"]
    for page in sorted(pages):
        for kind in ("first", "again"):
            rows = pages[page][kind]
            if not rows:
                continue
            busy = [r["ms"] for r in rows]
            cpu = [r.get("cpu_ms", 0) for r in rows]
            entry = {"n": len(rows), "busy_median": statistics.median(busy), "busy_p90": p90(busy),
                     "cpu_median": statistics.median(cpu), "cpu_p90": p90(cpu)}
            summary["pages"].setdefault(page, {})[kind] = entry
            lines.append(f"| {page} | {'first' if kind == 'first' else 'revisit'} | {entry['n']} | "
                         f"{entry['busy_median']:.1f} | {entry['busy_p90']:.1f} | {entry['cpu_median']:.1f} | {entry['cpu_p90']:.1f} |")
    reopen = []
    for path in groups["reopen"]:
        try:
            reopen += [r for r in json.load(open(path)) if "reopen" in r]
        except (OSError, ValueError):
            print(f"unreadable: {path}", file=sys.stderr)
    if reopen:
        cpu = [r["cpu_ms"] for r in reopen]
        stall = [r["worst_stall_ms"] for r in reopen]
        summary["reopen"] = {"n": len(reopen), "cpu_median": statistics.median(cpu), "worst_stall_median": statistics.median(stall),
                             "worst_stall_max": max(stall)}
        lines += ["", "## Window reopen", "", f"n {len(reopen)} · CPU ms median {statistics.median(cpu):.1f} · "
                  f"worst stall ms median {statistics.median(stall):.1f}, max {max(stall):.1f}"]
    for path in groups["idle"]:
        samples = []
        for line in open(path):
            parts = line.split()
            if len(parts) == 2:
                try:
                    samples.append((float(parts[0]), float(parts[1])))
                except ValueError:
                    pass
        if samples:
            cpu = [s[0] for s in samples]
            rss = [s[1] / 1024 for s in samples]
            summary["idle"] = {"n": len(samples), "cpu_median": statistics.median(cpu), "rss_mb_max": max(rss)}
            lines += ["", "## Idle (preview app, sample data)", "",
                      f"n {len(samples)} s · CPU % median {statistics.median(cpu):.1f} · memory max {max(rss):.0f} MB"]
    lines += ["", "Audio playing and the app hidden are measured on the Mac, not on CI (no real audio device or app state here)."]
    open(out_md, "w").write("\n".join(lines) + "\n")
    json.dump(summary, open(out_json, "w"), indent=1)
    print("\n".join(lines))
    return 0 if switches else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
