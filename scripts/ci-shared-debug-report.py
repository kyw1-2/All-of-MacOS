#!/usr/bin/env python3
"""AOM 7.49: compare exactly one cold attempt, and never publish savings on partial evidence."""
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import sys

LANES = ("suite", "light", "dark", "shared")
MODES = ("light", "dark")
SOURCE = "5700abec530896badf89a1e9369380916f3b9e4a"
TREE = "1782dd04ac4e22718ebefc5d50c749946113b8a2"
# Freeze the sorted XCTest names from 5700abe job 150617148766. The skip set
# must match BETWEEN jobs, not necessarily a historical runner's environment.
SUITE_ID = "98ff486d2ae97459389fe3d65a0ab5d27ee4fb918e896023479666d714bc5c96"
# 5700abe receipts 16615475145 and 16615316123. The setup guide is an
# untitled sheet: the background Workspace alone must not satisfy its launch.
TABS = {"02": "Automation", "03": "Window Tiling", "05": "Clipboard",
        "06": "Audio", "11": "Files", "13": "Menu Bar"}
EXTRAS = {"settings": "General", "setup-guide": "", "menubarpanel": "AOM Menu Bar Panel",
          "menu-settings": "Menu Bar", "launcher": "All of MacOS Launcher",
          "launcher-results": "All of MacOS Launcher", "launcher-detail": "All of MacOS Launcher"}


def require(condition, why):
    if not condition:
        raise ValueError(why)


def tests(text):
    totals = re.findall(r"Executed (\d+) tests, with (?:(\d+) tests? skipped and )?(\d+) failures?", text)
    require(totals, "missing XCTest summary")
    count, skipped, failed = (int(x or 0) for x in totals[-1])
    require(count > skipped and failed == 0, "no passing suite")
    active, outcomes = set(), {}
    for name, state in re.findall(r"Test Case ('[^'\n]+') (started|passed|skipped|failed)\b", text):
        if state == "started":
            require(name not in active and name not in outcomes, "duplicate test")
            active.add(name)
        else:
            require(name in active and state != "failed", "unmatched or failed test")
            active.remove(name)
            outcomes[name] = state
    omitted = sorted(name for name, state in outcomes.items() if state == "skipped")
    require(not active and len(outcomes) == count and len(omitted) == skipped,
            "unverified XCTest identities or missing terminal records")
    digest = hashlib.sha256("\n".join(sorted(outcomes)).encode()).hexdigest()
    return dict(count=count, test_names_sha256=digest, skipped=omitted)


def window(image):
    meta = json.loads(image.with_suffix(".json").read_text())
    with image.open("rb") as f:
        header = f.read(24)
        f.seek(-12, 2)
        trailer = f.read(12)
    require(header[:16] == b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"
            and trailer == b"\0\0\0\0IEND\xaeB\x60\x82"
            and list(struct.unpack(">II", header[16:])) == meta["png"], f"{image}: invalid PNG or size")
    require(meta["contract"] == "frame" and len(meta["frame"]) == 2
            and all(v > 0 for v in meta["frame"] + meta["png"])
            and [round(v * meta["backingScaleFactor"]) for v in meta["frame"]] == meta["png"],
            f"{image}: frame/scale differs from pixels")
    require(isinstance(meta["layout"], dict) and isinstance(meta["tables"], list),
            f"{image}: missing structure")
    if "requested" in meta:
        require(meta["fit"] == "asked" and meta["reached"] is True
                and meta["requested"] == meta["frame"], f"{image}: requested frame not reached")
    # Exclude file index and dynamic pixels; compare the named window's actual
    # dimensions, layout, table extents and synthetic lane identities instead.
    return {key: meta.get(key) for key in ("title", "frame", "contentLayoutRect", "png",
        "backingScaleFactor", "requested", "layout", "tables", "menuBarSample")}


def scene(name, mode, images):
    require(name.endswith("-" + mode), f"{name}: wrong appearance")
    key = name[:-(len(mode) + 1)]
    tab = re.fullmatch(r"tab(\d{2})-(980x652|1320x860)", key)
    target = TABS[tab[1]] if tab else EXTRAS[key]
    require(len(images) == (1 if tab else 2), f"{name}: missing or unexpected windows")
    by_title = {item["title"]: item for item in map(window, images)}
    require(set(by_title) == ({target} if tab else {target, "Workspace"}),
            f"{name}: missing intended window or duplicate background")
    front = by_title[target]
    if tab:
        require(front["requested"] == [int(n) for n in tab[2].split("x")], f"{name}: wrong tab size")
        sample = front["menuBarSample"]
        require([len(sample[k]) for k in ("shown", "hidden", "alwaysHidden")] == [9, 6, 3],
                f"{name}: incomplete sample")
        if tab[1] == "02":
            require("Automation" in front["layout"], f"{name}: missing layout")
    elif key == "setup-guide":
        require(front["frame"] == [640, 540], f"{name}: not the setup sheet")
    return dict(target=front, backing=by_title.get("Workspace"))


def previews(root, mode):
    path = root / mode
    require((path / "sha256").read_text() == (root / "sha256").read_text(), f"{path}: changed binary")
    plan = (path / "plan.txt").read_text().splitlines()
    require(plan == ["scope=manual", f"modes={mode}", "sizes=" + os.environ["SNAPSHOT_SIZES"],
                     "tabs=" + os.environ["SNAPSHOT_TABS"], "extras=" + os.environ["SNAPSHOT_EXTRAS"]],
            f"{path}: unexpected fixture")
    for issue in ("failures", "runtime-issues", "unverified"):
        log = path / f"{issue}.txt"
        require(not log.exists() or not log.stat().st_size, f"{path}: {issue}")
    expected = (path / "expected").read_text().splitlines()
    require(len(expected) == len({line.split()[0] for line in expected}) == 19, f"{path}: incomplete plan")
    windows = {}
    for line in expected:
        name, minimum, _ = line.split(maxsplit=2)
        images = sorted(path.glob(name + "-w*.png"))
        require(len(images) >= int(minimum), f"{name}: too few windows")
        windows[line] = scene(name, mode, images)
    require(len(list(path.glob("*.png"))) == len(list(path.glob("*.json"))) == 26,
            f"{path}: missing or extra pictures/reports")
    return windows


def at(job, key):
    return datetime.fromisoformat(job[key].replace("Z", "+00:00"))


def seconds(end, start):
    elapsed = round((end - start).total_seconds())
    require(elapsed >= 0, "non-monotonic job timestamp")
    return elapsed


def timings(run, records, attempt):
    require(run["id"] == int(os.environ["GITHUB_RUN_ID"]) and run["head_sha"] == os.environ["GITHUB_SHA"]
            and run["event"] == "push" and run["run_attempt"] == attempt, "wrong workflow attempt")
    jobs = {job["name"]: job for job in records}
    require(len(jobs) == len(records), "duplicated job")
    gate = jobs["Freeze fixture"]
    require(gate["conclusion"] == "success" and gate["run_attempt"] == attempt, "failed or stale gate")
    ready = at(gate, "completed_at")
    origin = at(run, "created_at" if attempt == 1 else "run_started_at")
    data = {}
    for name in LANES:
        job = jobs["Cold " + name]
        require(job["conclusion"] == "success" and job["run_attempt"] == attempt, f"{name}: failed or stale job")
        created, start, end = (at(job, field) for field in ("created_at", "started_at", "completed_at"))
        steps = {s["name"]: seconds(at(s, "completed_at"), at(s, "started_at"))
                 for s in job["steps"] if s["conclusion"] == "success"}
        suite = name in ("suite", "shared")
        require(("Full swift test" in steps) == suite and ("Independent swift build" in steps) != suite
                and ("Helper and extension checks" in steps) == suite
                and ("Render selected appearances" in steps) == (name != "suite")
                and "Require an existing debug executable without a fallback build" in steps,
                f"{name}: wrong work performed")
        data[name] = dict(queue=seconds(start, created), from_gate=seconds(end, ready),
                          from_trigger=seconds(end, origin), running=seconds(end, start),
                          test_or_build=steps["Full swift test" if suite else "Independent swift build"],
                          render=steps.get("Render selected appearances", 0))
    return data


def main():
    attempt = int(os.environ["GITHUB_RUN_ATTEMPT"])
    data = timings(json.loads(Path("report/run.json").read_text()),
                   json.loads(Path("report/jobs.json").read_text()), attempt)
    prefix = f"debug749-{attempt}-"
    lanes = {lane: Path("evidence") / (prefix + lane) for lane in LANES}
    for root in lanes.values():
        require((root / "source").read_text().splitlines() == [SOURCE, TREE], f"{root}: wrong source")
        require(re.fullmatch("[0-9a-f]{64}", (root / "sha256").read_text().strip()), f"{root}: no digest")
    runners = {(d / "runner").read_text() for d in lanes.values()}
    require(len(runners) == 1 and "hw.ncpu:" in next(iter(runners)), "runner or toolchain differs")
    shared = lanes["shared"]
    suite = tests((lanes["suite"] / "suite").read_text())
    require(suite == tests((shared / "suite").read_text()), "different XCTest names or skip identities")
    require(suite["count"] == 1346 and suite["test_names_sha256"] == SUITE_ID, "historical test manifest changed")
    coverage = {}
    for mode in MODES:
        separate, combined = previews(lanes[mode], mode), previews(shared, mode)
        require(separate == combined, f"{mode}: launch plan, target, layout, dimensions or tables differ")
        coverage[mode] = {line.split()[0]: item for line, item in combined.items()}
    def digests(root, mode):
        return {hashlib.sha256(p.read_bytes()).digest() for p in (root / mode).glob("tab*.png")}
    require(digests(shared, "light") != digests(shared, "dark") and
            digests(lanes["light"], "light") != digests(lanes["dark"], "dark"), "same light/dark tab set")
    Path("report/parity.json").write_text(json.dumps(
        dict(source=SOURCE, tree=TREE, tests=suite, windows=coverage, lane_seconds=data), indent=2) + "\n")
    print("## 7.49 cold Debug trial (one sample, not signed Release)")
    print(f"Source: {SOURCE}. Same {suite['count']} named tests incl. {len(suite['skipped'])} exact skips.")
    print("38 named target windows + 14 backing Workspaces matched across layouts, sizes and tables.")
    print("Shared binary SHA-256: " + (shared / "sha256").read_text().strip())
    print("\n| Mac lane | Job queue | Running | Gate → done | Trigger → done | Test/build | Render |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    for name, row in data.items():
        print(f"| {name} | {row['queue']} | {row['running']} | {row['from_gate']} | "
              f"{row['from_trigger']} | {row['test_or_build']} | {row['render']} |")
    print("\n| Metric | Separate | Shared | Saved (+) or lost (-) |")
    print("|---|---:|---:|---:|")
    for label, key, reduce in (("Mac runner minutes", "running", sum),
                               ("Unqueued ideal critical path (s)", "running", max),
                               ("Fixture done → last Mac done (s)", "from_gate", max),
                               ("Trigger → last Mac done (s)", "from_trigger", max)):
        before = reduce(data[k][key] for k in LANES[:-1])
        after = data["shared"][key]
        if reduce is sum:
            print(f"| {label} | {before/60:.2f} | {after/60:.2f} | {(before-after)/60:+.2f} |")
        else:
            print(f"| {label} | {before} | {after} | {before-after:+d} |")
    print("\nQueue = job creation → start. Trigger includes the common preflight, not the report job. "
          "Reruns use attempt start. Mac minutes are active time, not billed minutes. "
          "No explicit cache restore. No pixel, keyboard focus or warm-cache claim. "
          "If fewer minutes cost more latency, measure artifact transfer before fanout.")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError, TypeError, OSError, IndexError, struct.error) as error:
        print(f"\n**No valid comparison:** {error}")
        sys.exit(1)
