#!/usr/bin/env python3
"""7.35 (P1-12): sums up AOM's page benchmark runs (--aom-preview-bench).

  summarize-bench.py OUT.md OUT.json RUNNER_LABEL bench-*.json
      [--reopen reopen-*.json] [--idle idle.txt] [--expect-runs N] [--launch-page TITLE]

Per page and kind of switch — "first" (built for the first time), "rebuilt"
(built again after falling out of the pages kept alive) and "cached" (shown
again) — the median and the 90th percentile of the main thread's busy time
and CPU time, and the number of samples. Reopen runs: median CPU and worst
stall. Idle: the preview app's CPU and memory while nothing happens.
Thresholds are not set here; they come from the spread these runs show.

7.37 (B1): a summary is a success only when it is complete. With
--expect-runs N it fails (exit 1, the problems listed in the summary) when a
bench or reopen file is missing or unreadable, when fewer files than N were
read, when a row has no page, time or CPU time, when a page has fewer than N
rebuilt or cached samples (or N first visits, except the page shown at
launch, Workspace unless --launch-page names another), when a reopen file has fewer than 6 reopenings, or when there are
fewer than 20 idle samples. Older files without "kind" count "first" rows as
first and the rest as rebuilt.
"""
import json
import statistics
import sys

REOPEN_CYCLES = 6
MIN_IDLE_SAMPLES = 20
KINDS = ("first", "rebuilt", "cached")


def p90(values):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(round(0.9 * (len(ordered) - 1))))]


def parse_args(argv):
    out_md, out_json, runner = argv[1], argv[2], argv[3]
    groups, current, expect, launch = {"bench": [], "reopen": [], "idle": []}, "bench", None, "Workspace"
    rest = iter(argv[4:])
    for item in rest:
        if item in ("--reopen", "--idle"):
            current = item[2:]
        elif item == "--expect-runs":
            expect = int(next(rest))
        elif item == "--launch-page":
            launch = next(rest)
        else:
            groups[current].append(item)
    return out_md, out_json, runner, groups, expect, launch


def read_rows(path, problems):
    try:
        with open(path) as handle:
            rows = json.load(handle)
    except (OSError, ValueError) as error:
        problems.append(f"unreadable: {path} ({error.__class__.__name__})")
        return None
    if not isinstance(rows, list) or not rows:
        problems.append(f"no results in {path}")
        return None
    return rows


def kind_of(row):
    kind = row.get("kind")
    if kind in KINDS:
        return kind
    return "first" if row.get("first") else "rebuilt"


def summarize(groups, runner, expect, launch="Workspace"):
    problems = []
    switches, files_read = [], 0
    for path in groups["bench"]:
        rows = read_rows(path, problems)
        if rows is None:
            continue
        files_read += 1
        for index, row in enumerate(rows):
            missing = [key for key in ("page", "ms", "cpu_ms") if key not in row]
            if missing:
                problems.append(f"{path} row {index}: no {', '.join(missing)}")
                continue
            switches.append(row)
    if expect is not None and files_read < expect:
        problems.append(f"{files_read} of {expect} bench runs read")

    pages = {}
    for row in switches:
        pages.setdefault(row["page"], {kind: [] for kind in KINDS})[kind_of(row)].append(row)
    summary = {"runner": runner, "files": files_read, "pages": {}}
    lines = [f"## Page switches ({runner}, {files_read} runs)", "",
             "| Page | Switch | n | busy ms median | busy ms p90 | CPU ms median | CPU ms p90 |",
             "|---|---|---|---|---|---|---|"]
    for page in sorted(pages):
        for kind in KINDS:
            rows = pages[page][kind]
            if not rows:
                continue
            busy = [row["ms"] for row in rows]
            cpu = [row["cpu_ms"] for row in rows]
            entry = {"n": len(rows), "busy_median": statistics.median(busy), "busy_p90": p90(busy),
                     "cpu_median": statistics.median(cpu), "cpu_p90": p90(cpu)}
            summary["pages"].setdefault(page, {})[kind] = entry
            lines.append(f"| {page} | {kind} | {entry['n']} | {entry['busy_median']:.1f} | {entry['busy_p90']:.1f} | "
                         f"{entry['cpu_median']:.1f} | {entry['cpu_p90']:.1f} |")
    if expect is not None and switches:
        # The page shown at launch is built before the benchmark starts.
        for page, kinds in sorted(pages.items()):
            for kind in KINDS:
                if kind == "first" and page == launch:
                    continue
                if len(kinds[kind]) < expect:
                    problems.append(f"{page}: {len(kinds[kind])} {kind} samples, {expect} needed")
    if not switches:
        problems.append("no page switches")

    reopen, reopen_files = [], 0
    for path in groups["reopen"]:
        rows = read_rows(path, problems)
        if rows is None:
            continue
        reopen_files += 1
        rows = [row for row in rows if "reopen" in row]
        if len(rows) < REOPEN_CYCLES:
            problems.append(f"{path}: {len(rows)} reopenings, {REOPEN_CYCLES} needed")
        for index, row in enumerate(rows):
            missing = [key for key in ("cpu_ms", "worst_stall_ms") if key not in row]
            if missing:
                problems.append(f"{path} reopen {index}: no {', '.join(missing)}")
                continue
            reopen.append(row)
    if expect is not None and reopen_files < expect:
        problems.append(f"{reopen_files} of {expect} reopen runs read")
    if reopen:
        cpu = [row["cpu_ms"] for row in reopen]
        stall = [row["worst_stall_ms"] for row in reopen]
        summary["reopen"] = {"n": len(reopen), "cpu_median": statistics.median(cpu),
                             "worst_stall_median": statistics.median(stall), "worst_stall_max": max(stall)}
        lines += ["", "## Window reopen", "", f"n {len(reopen)} · CPU ms median {statistics.median(cpu):.1f} · "
                  f"worst stall ms median {statistics.median(stall):.1f}, max {max(stall):.1f}"]

    idle_samples = []
    for path in groups["idle"]:
        try:
            with open(path) as handle:
                for line in handle:
                    parts = line.split()
                    if len(parts) == 2:
                        try:
                            idle_samples.append((float(parts[0]), float(parts[1])))
                        except ValueError:
                            pass
        except OSError:
            problems.append(f"unreadable: {path}")
    if idle_samples:
        cpu = [sample[0] for sample in idle_samples]
        rss = [sample[1] / 1024 for sample in idle_samples]
        summary["idle"] = {"n": len(idle_samples), "cpu_median": statistics.median(cpu), "rss_mb_max": max(rss)}
        lines += ["", "## Idle (preview app, sample data)", "",
                  f"n {len(idle_samples)} s · CPU % median {statistics.median(cpu):.1f} · memory max {max(rss):.0f} MB"]
    if expect is not None and len(idle_samples) < MIN_IDLE_SAMPLES:
        problems.append(f"{len(idle_samples)} idle samples, {MIN_IDLE_SAMPLES} needed")

    lines += ["", "`ms` runs from the tab's selection to the main run loop's next wait: not the moment pixels show, "
              "nor the delay a person's input sees.",
              "Audio playing and the app hidden are measured on the Mac, not on CI (no real audio device or app state here)."]
    summary["problems"] = problems
    if problems:
        lines += ["", "## Incomplete", ""] + [f"- {problem}" for problem in problems]
    return summary, lines, problems


def main(argv):
    out_md, out_json, runner, groups, expect, launch = parse_args(argv)
    summary, lines, problems = summarize(groups, runner, expect, launch)
    with open(out_md, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    with open(out_json, "w") as handle:
        json.dump(summary, handle, indent=1)
    print("\n".join(lines))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
