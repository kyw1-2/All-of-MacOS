#!/bin/bash
# CI only. Test the real WebP loader under Hardened Runtime in a disposable
# copy signed by the SAME release identity. Never re-sign or launch the shippable
# app. A negative result is evidence against rollout, not a reason to relax LV.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == macOS && -d ${RUNNER_TEMP:?} ]] ||
    { echo 'This experiment is for a disposable macOS CI runner only.' >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/All of MacOS.app"
[[ -d "$app" ]]
codesign --verify --deep --strict "$app"
codesign -d --verbose=2 "$app" 2>&1 | grep -Fx 'Authority=AOM Dev' >/dev/null
selector="$("$root/scripts/resolve-signing-identity.sh" 'AOM Dev')"
trial="$(mktemp -d "$RUNNER_TEMP/aom-hr-trial.XXXXXX")"
trap 'rm -rf "$trial"' EXIT
candidate="$trial/All of MacOS.app"
/usr/bin/ditto "$app" "$candidate"
/usr/bin/codesign --force --options runtime --sign "$selector" --entitlements "$root/AllOfMacOS/AllOfMacOS.entitlements" "$candidate"
codesign --verify --deep --strict "$candidate"
codesign -d --verbose=4 "$candidate" 2>&1 | grep -E '^CodeDirectory .*flags=.*\([^)]*runtime' >/dev/null
# A broken startup/awaited framework must leave a bounded, negative receipt,
# not consume the signed job's entire timeout. Setup/signature failures above
# still fail this job. A positive receipt requires both process and image data.
python3 -I - "$candidate/Contents/MacOS/AllOfMacOS" "$trial/result.json" <<'PY' | tee -a "${GITHUB_STEP_SUMMARY:?}"
import json, pathlib, subprocess, sys
app, report = sys.argv[1], pathlib.Path(sys.argv[2])
print("### Hardened copy: bundled WebP compatibility (experimental)")
try:
    result = subprocess.run([app, "--aom-selftest-webp", report], timeout=45, check=False)
except subprocess.TimeoutExpired:
    issue = "self-test did not exit within 45 seconds"
else:
    try:
        record = json.loads(report.read_bytes())
    except (OSError, ValueError):
        record = {}
    if not isinstance(record, dict): record = {}
    if result.returncode == 0 and record.get("success") is True and record.get("codec") is True:
        issue = ""
    elif record.get("codec") is False:
        issue = "bundled codec unavailable"
    elif record.get("success") is False:
        issue = "codec or image comparison failed"
    else:
        issue = f"process exited {result.returncode}; no verified successful report"
if issue:
    print(f"Encode/decode did **not** verify: {issue}. Do not promote full-app hardening.")
else:
    print("Encode/decode passed with CS_RUNTIME and the release identity on this runner.")
print("The published app was not re-signed. AU loading, camera, Apple Events, prior TCC grants, "
      "and hardware-helper recovery were not exercised by this check.")
PY
