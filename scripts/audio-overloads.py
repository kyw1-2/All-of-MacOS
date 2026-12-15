#!/usr/bin/env python3
"""Count structured Core Audio overloads without exporting raw log messages."""
import argparse
from collections import defaultdict
from datetime import datetime
import json
import math
import re
import statistics
import subprocess
import sys


def field(line, key):
    match = re.search(r'"' + re.escape(key) + r'"\s*:\s*("[^"]*"|[^,\]\}]+)', line)
    return match.group(1).strip().strip('"') if match else ""


def number(line, key):
    try:
        value = float(field(line, key))
        return value if math.isfinite(value) else None
    except ValueError:
        return None


def classify(line):
    line = line.replace(r'\"', '"')
    if field(line, "issue_type").casefold() != "overload":
        return None
    owner = field(line, "HostApplicationDisplayID").casefold()
    if owner == "com.kyw.allofmacos":
        client = "AOM"
    elif owner == "com.google.chrome" or owner.startswith("com.google.chrome."):
        client = "Chrome"
    elif not owner or owner in {"<private>", "unknown", "null", "(null)"}:
        client = "Unknown"
    else:
        client = "Other"
    transport = field(line, "output_device_transport_list").casefold()
    output = next((label for token, label in (
        ("airplay", "AirPlay"), ("bluetooth", "Bluetooth"), ("built-in", "Built-in"),
        ("builtin", "Built-in"), ("hdmi", "HDMI"), ("usb", "USB")
    ) if token in transport), "Unknown" if not transport or "unknown" in transport or "<private>" in transport else "Other")
    cause = re.sub(r"[^a-z]", "", field(line, "cause").casefold())
    late = number(line, "safety_violation_sample_gap")
    if "safetyviolation" in cause:
        reason = "Safety violation"
    elif "timeout" in cause:
        reason = "Timeout"
    elif not cause and late is not None and late > 0:
        reason = "Reported safety gap"
    elif cause:
        reason = "Other"
    else:
        reason = "Unknown"
    def whole(name):
        value = number(line, name)
        return int(value) if value is not None and value > 0 and value.is_integer() else None
    return (client, output, reason, whole("io_buffer_size"), whole("sample_rate"),
            number(line, "HAL_client_IO_duration"), number(line, "safety_violation_sample_gap"))


def census(lines):
    groups = defaultdict(list)
    for line in lines:
        row = classify(line)
        if row:
            groups[row[:5]].append(row[5:])
    result = []
    for k, records in sorted(groups.items(), key=lambda x: (-len(x[1]), str(x[0]))):
        client, output, cause, frames, rate = k
        times = [v / 1000 for v, _ in records if v is not None and v >= 0]
        gaps = [v for _, v in records if v is not None and v >= 0]
        result.append(dict(client=client, output=output, cause=cause, bufferFrames=frames,
                           sampleRateHz=rate, count=len(records),
                           medianIOUs=round(statistics.median(times), 2) if times else None,
                           maxIOUs=round(max(times), 2) if times else None,
                           medianLateFrames=statistics.median(gaps) if gaps else None,
                           maxLateFrames=max(gaps) if gaps else None))
    return dict(total=sum(row["count"] for row in result), groups=result)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--last", default="1h", help="Duration such as 20m or 2h")
    cli.add_argument("--start", help="Local start, YYYY-MM-DD HH:MM:SS")
    cli.add_argument("--end", help="Local end, YYYY-MM-DD HH:MM:SS")
    args = cli.parse_args()
    if args.start or args.end:
        if not (args.start and args.end):
            cli.error("Use --start and --end together.")
        try:
            start = datetime.strptime(args.start, "%Y-%m-%d %H:%M:%S")
            end = datetime.strptime(args.end, "%Y-%m-%d %H:%M:%S")
        except ValueError:
            cli.error("Use YYYY-MM-DD HH:MM:SS local timestamps.")
        if not 0 < (end - start).total_seconds() <= 24 * 3600:
            cli.error("Choose a positive interval no longer than one day.")
        when = ["--start", args.start, "--end", args.end]
        window = {"startLocal": args.start, "endLocal": args.end}
    else:
        duration = re.fullmatch(r"([1-9]\d{0,3})([mh])", args.last)
        if not duration or int(duration[1]) * (60 if duration[2] == "h" else 1) > 1440:
            cli.error("Choose a positive number of minutes or hours, up to one day.")
        when = ["--last", args.last]
        window = {"last": args.last}
    cmd = ["/usr/bin/log", "show", *when, "--style", "compact", "--predicate",
           'process == "coreaudiod" AND eventMessage CONTAINS "issue_type" AND eventMessage CONTAINS "overload"']
    try:
        runs = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=90, check=True)
    except (OSError, subprocess.SubprocessError):
        sys.exit("Unable to read Core Audio logs for this range; no result.")
    print(json.dumps({"window": window, **census(runs.stdout.splitlines()),
                      "limit": "Counts available structured log reports only; no reports is not proof of no crackle."}, indent=2))


if __name__ == "__main__":
    main()
