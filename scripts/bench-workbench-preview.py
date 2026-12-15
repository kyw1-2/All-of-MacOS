#!/usr/bin/env python3
"""Same-runner A/B for time to first isolated Workbench preview and RSS.

Both inputs must be debug binaries configured with the same flags. This
includes the renderer's fixed settle delay, not installed-app cold start.
"""
import argparse
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time

SCENES = {1: "Workspace", 5: "Clipboard", 6: "Audio", 11: "Files", 13: "Menu Bar"}
SIZE = [980, 652]


def capture(binary, tab):
    title = SCENES[tab]
    with tempfile.TemporaryDirectory(prefix="aom-workbench-bench-", dir=os.getenv("TMPDIR")) as run:
        root = Path(run).resolve()
        state, output = root / "state", root / "frames"
        state.mkdir()
        output.mkdir()
        started = time.monotonic_ns()
        flags = [
            str(binary), "--aom-ui-preview", str(state), "--aom-preview-snapshot", str(output),
            "--aom-preview-snapshot-delay", "0.5", "--aom-preview-size", "980x652",
            "--aom-preview-tab", str(tab), "--aom-preview-activate", "--aom-preview-sample-data",
            "--aom-preview-menubar-sample", "--aom-preview-insights-sample",
        ]
        with (root / "preview.log").open("wb") as log:
            proc = subprocess.Popen(flags, stdout=log, stderr=subprocess.STDOUT)
            try:
                while time.monotonic_ns() - started < 20_000_000_000:
                    if proc.poll() is not None:
                        raise RuntimeError(f"{binary.name}: {title} exited {proc.returncode}")
                    for png in output.glob("window-*.png"):
                        meta = png.with_suffix(".json")
                        if not meta.is_file() or png.stat().st_size < 64:
                            continue
                        frame = json.loads(meta.read_text())
                        if frame.get("title") != title or frame.get("requested") != SIZE or frame.get("reached") is not True:
                            continue
                        # Report only a completed PNG, not creation of an empty file.
                        with png.open("rb") as image:
                            image.seek(-12, 2)
                            if image.read(8) != b"\x00\x00\x00\x00IEND":
                                continue
                        millis = (time.monotonic_ns() - started) / 1_000_000
                        rss = subprocess.check_output(["/bin/ps", "-o", "rss=", "-p", str(proc.pid)], text=True)
                        return {"ms": round(millis, 2), "rssKiB": int(rss.strip())}
                    time.sleep(0.015)
                raise TimeoutError(f"{binary.name}: no usable {title} frame")
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("base", type=Path)
    cli.add_argument("candidate", type=Path)
    cli.add_argument("report", type=Path)
    args = cli.parse_args()
    binaries = {"base": args.base.resolve(strict=True), "candidate": args.candidate.resolve(strict=True)}
    records = []
    # Warm each process family once. Measured runs remain separate processes
    # with new, isolated state and alternating order on the same display.
    capture(binaries["base"], 1)
    capture(binaries["candidate"], 1)
    for rep in range(6):
        order = ("base", "candidate") if rep % 2 == 0 else ("candidate", "base")
        for tab, name in SCENES.items():
            for lane in order:
                data = capture(binaries[lane], tab)
                records.append({"run": rep + 1, "scene": name, "lane": lane, **data})
                print(f"{rep + 1} {name} {lane}: {data['ms']} ms, {data['rssKiB']} KiB", flush=True)
    summaries = {}
    failures = []
    for name in SCENES.values():
        values = {lane: [r for r in records if r["scene"] == name and r["lane"] == lane] for lane in binaries}
        med = {lane: statistics.median(r["ms"] for r in values[lane]) for lane in binaries}
        rss = {lane: statistics.median(r["rssKiB"] for r in values[lane]) for lane in binaries}
        delta = med["candidate"] - med["base"]
        limit = max(180, med["base"] * 0.12)
        if delta > limit:
            failures.append(name)
        summaries[name] = {"medianMs": med, "deltaMs": round(delta, 2), "grossRegressionLimitMs": round(limit, 2),
                           "medianRSSKiB": rss}
    args.report.write_text(json.dumps({"samples": records, "summary": summaries, "regressions": failures}, indent=2) + "\n")
    for name, result in summaries.items():
        print(name, json.dumps(result, sort_keys=True))
    if failures:
        raise SystemExit("Preview regression above threshold: " + ", ".join(failures))


if __name__ == "__main__":
    main()
