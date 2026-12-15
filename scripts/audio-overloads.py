#!/usr/bin/env python3
"""Count structured Core Audio overloads without exporting raw log messages."""
import argparse
from collections import defaultdict
from datetime import datetime
import json
import math
from pathlib import PurePosixPath
import re
import statistics
import subprocess
import sys

ANALYTICS_PREDICATE = ('process == "coreaudiod" AND subsystem == "com.apple.audioanalytics" AND category == "carc" '
                       'AND eventMessage CONTAINS "issue_type" AND eventMessage CONTAINS "overload"')
APP_PREDICATE = ('process == "AllOfMacOS" AND subsystem == "com.kyw.allofmacos" AND category == "audio-overload" '
                 'AND eventMessage BEGINSWITH "AOMAudioHALOverload "')
APP_PREFIX = "AOMAudioHALOverload "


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
    # The observed scalar is a transport label, not a device identity.
    # Multiple or malformed labels cannot identify one output transport.
    output = {
        "airplay": "AirPlay", "bluetooth": "Bluetooth", "built-in": "Built-in",
        "builtin": "Built-in", "hdmi": "HDMI", "usb": "USB",
    }.get(transport, "Unknown" if not transport or not transport.isalpha() or transport == "unknown" else "Other")
    cause = re.sub(r"[^a-z]", "", field(line, "cause").casefold())
    if cause in ("unknown", "private", "null"):
        cause = ""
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


def timestamp(value):
    if not isinstance(value, str):
        return None
    try:
        date = datetime.fromisoformat(value)
        return date.isoformat(timespec="microseconds") if date.tzinfo is not None else None
    except ValueError:
        return None


def positive_integer(value, *, zero=False, limit=2**32-1):
    return value if type(value) is int and int(not zero) <= value <= limit else None


def event_row(log):
    """Return safe fields only. Never join a client report to a device by proximity."""
    if not isinstance(log, dict):
        return None
    path = log.get("processImagePath")
    process = PurePosixPath(path).name if isinstance(path, str) else None
    msg = log.get("eventMessage")
    if not isinstance(msg, str):
        return None
    source = (process, log.get("subsystem"), log.get("category"))
    if source == ("coreaudiod", "com.apple.audioanalytics", "carc"):
        row = classify(msg)
        reported = timestamp(log.get("timestamp"))
        if row is None or reported is None:
            return None
        client, transport, cause, frames, rate, duration, gap = row
        return dict(evidence="coreaudiod-analytics", timestamp=reported, timeBasis="analytics-log",
                    count=1, client=client, transport=None if transport == "Unknown" else transport,
                    output=None, trackedAOMTaps=None, recentDefaultChangeMS=None, recentWakeMS=None,
                    reason=cause, ioBufferFrames=frames, sampleRateHz=rate,
                    clientIOUs=duration / 1000 if duration is not None and duration >= 0 else None,
                    safetyGapFrames=gap if gap is not None and gap >= 0 else None)
    if source != ("AllOfMacOS", "com.kyw.allofmacos", "audio-overload") or not msg.startswith(APP_PREFIX):
        return None
    try:
        payload = json.loads(msg[len(APP_PREFIX):])
    except json.JSONDecodeError:
        return None
    if not isinstance(payload, dict) or payload.get("evidence") != "aom-hal-notice":
        return None
    aggregate = payload.get("scope") == "privateAggregate"
    if not aggregate and payload.get("scope") != "physicalDevice":
        return None
    status = payload.get("status")
    lost = status == "lost-context"
    count = positive_integer(payload.get("count"), limit=2**64-1)
    reported = timestamp(payload.get("timestamp"))
    if not (count and reported and (lost or (status == "notice" and count == 1))):
        return None
    output = payload.get("output")
    confirmed = (not lost and isinstance(output, str) and re.fullmatch(r"out-[0-9a-f]{16}", output)
                 and payload.get("transport") == "AirPlay"
                 and payload.get("identityEvidence") == "listener-object-validated-at-drain")
    window = 5000
    read_int = lambda key, **options: None if lost else positive_integer(payload.get(key), **options)
    frames = read_int("ioBufferFrames")
    evidence = "last-aggregate-callback" if aggregate else "last-device-configuration"
    if payload.get("bufferEvidence") != evidence:
        frames = None
    return dict(evidence="aom-hal-notice", timestamp=reported, timeBasis="drain" if lost else "notice-delivery",
                count=count, status=status, scope=payload["scope"],
                streamSession=positive_integer(payload.get("streamSession"), limit=2**64-1) if aggregate else None,
                transport="AirPlay" if confirmed else None, output=output if confirmed else None,
                ioBufferFrames=frames, bufferEvidence=evidence if frames is not None else None,
                trackedAOMTaps=read_int("trackedAOMTaps", zero=True),
                recentDefaultChangeMS=read_int("recentDefaultChangeMS", zero=True, limit=window),
                recentWakeMS=read_int("recentWakeMS", zero=True, limit=window),
                recentWindowMS=window)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--last", default="1h", help="Duration such as 20m or 2h")
    cli.add_argument("--start", help="Local start, YYYY-MM-DD HH:MM:SS")
    cli.add_argument("--end", help="Local end, YYYY-MM-DD HH:MM:SS")
    cli.add_argument("--event-lines", action="store_true",
                     help="One JSON line per OS analytics record, AOM HAL notice, or AOM missing-context batch; never join the two sources.")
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
    predicate = f"({ANALYTICS_PREDICATE}) OR ({APP_PREDICATE})" if args.event_lines else ANALYTICS_PREDICATE
    cmd = ["/usr/bin/log", "show", *when, "--style", "ndjson" if args.event_lines else "compact", "--predicate", predicate]
    try:
        runs = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=90, check=True)
    except (OSError, subprocess.SubprocessError):
        sys.exit("Unable to read Core Audio logs for this range; no result.")
    if args.event_lines:
        for line in runs.stdout.splitlines():
            try:
                row = event_row(json.loads(line))
            except json.JSONDecodeError:
                continue
            if row is not None:
                print(json.dumps(row, separators=(",", ":")))
    else:
        print(json.dumps({"window": window, **census(runs.stdout.splitlines()),
                          "limit": "Counts available structured log reports only; no reports is not proof of no crackle."}, indent=2))


if __name__ == "__main__":
    main()
